// A PS3 disc image: ISO 9660 in 2048-byte sectors. Sector 0 lists the plain areas; all between them is encrypted on the disc and in raw dumps
// (AES-128-CBC with the disc's key, the sector's number as the IV); a "decrypted" ISO is the same with those areas in the clear.
package fix

import "core:crypto/aes"
import "core:encoding/hex"
import "core:os"
import "core:path/filepath"
import "core:strings"

SECTOR :: 2048

Iso :: struct {
	f:         ^os.File,
	size:      i64,
	plain:     [dynamic][2]u32, // the plain areas, first and last sector
	encrypted: bool,
	bare:      bool, // not an ISO: the game's EBOOT.BIN itself
	folder:    bool, // and that one found in the folder of an unpacked game
	has_key:   bool,
	ecb:       aes.Context_ECB,
	eboot:     u32, // sector
	eboot_len: u32,
	room:      i64, // bytes from there to whatever comes next
	records:   [dynamic]i64, // where the directories keep EBOOT.BIN's length (one entry per volume descriptor)
	id:        string, // from sector 1, such as BLUS-30416
}

iso_open :: proc(path: string) -> (iso: Iso, err: string) {
	e: os.Error
	path := path
	if os.is_dir(path) {
		path = game_program(path)
		if path == "" {return iso, "There is no game program (PS3_GAME/USRDIR/EBOOT.BIN) in this folder."}
		iso.folder = true
	}
	iso.f, e = os.open(path)
	if e != nil {return iso, "The ISO could not be opened."}
	iso.size, _ = os.file_size(iso.f)
	b: [2 * SECTOR]u8
	NOT :: "This file is neither a PS3 game ISO nor an EBOOT.BIN."
	head: [4]u8
	if n, _ := os.read_at(iso.f, head[:], 0); n == 4 && string(head[:]) == "SCE\x00" && iso.size > 1 << 16 && iso.size < 64 << 20 {
		iso.bare, iso.eboot_len = true, u32(iso.size)
		iso.id = strings.clone("-")
		return iso, ""
	}
	if iso.size < 1 << 20 || iso.size % SECTOR != 0 || !read_raw(&iso, 0, b[:]) {return iso, NOT}
	if string(b[SECTOR:][:12]) != "PlayStation3" {return iso, NOT}
	n := be32(b[:], 0)
	if n < 1 || n > 250 {return iso, NOT}
	last := i64(-1)
	for i in 0 ..< int(n) {
		r := [2]u32{be32(b[:], 8 + 8 * i), be32(b[:], 12 + 8 * i)}
		if i64(r[0]) <= last || r[1] < r[0] {return iso, NOT}
		last = i64(r[1])
		append(&iso.plain, r)
	}
	iso.id = strings.clone(strings.trim_right(string(b[SECTOR + 16:][:32]), " \x00"))
	return iso, find_eboot(&iso)
}

// the EBOOT.BIN of an unpacked game: `dir` is the disc's folder, its PS3_GAME, or USRDIR. "": there is none
@(private)
game_program :: proc(dir: string) -> string {
	for sub in ([3][]string{{dir, "PS3_GAME", "USRDIR", "EBOOT.BIN"}, {dir, "USRDIR", "EBOOT.BIN"}, {dir, "EBOOT.BIN"}}) {
		if p, e := filepath.join(sub, context.temp_allocator); e == nil && os.is_file(p) {return p}
	}
	return ""
}

iso_close :: proc(iso: ^Iso) {
	if iso.f != nil {os.close(iso.f)}
	delete(iso.plain)
	delete(iso.records)
	delete(iso.id)
	aes.reset_ecb(&iso.ecb)
	iso^ = {}
}

@(private)
read_raw :: proc(iso: ^Iso, sector: i64, b: []u8) -> bool {
	at := sector * SECTOR
	b := b
	if iso.bare && at + i64(len(b)) > iso.size {b = b[:iso.size - at]} // (its last sector is not a whole one)
	if at < 0 || at + i64(len(b)) > iso.size {return false}
	for len(b) > 0 {
		n, e := os.read_at(iso.f, b, at)
		if n <= 0 || (e != nil && n < len(b)) {return false}
		b = b[n:]
		at += i64(n)
	}
	return true
}

// whole sectors, in the clear when the disc's key is known
iso_read :: proc(iso: ^Iso, sector: i64, b: []u8) -> bool {
	read_raw(iso, sector, b) or_return
	if iso.has_key {iso_decrypt(iso, sector, b)}
	return true
}

iso_decrypt :: proc(iso: ^Iso, sector: i64, b: []u8) {
	k := 0
	for i in 0 ..< len(b) / SECTOR {
		s := u32(sector) + u32(i)
		for k < len(iso.plain) && iso.plain[k][1] < s {k += 1}
		if k < len(iso.plain) && iso.plain[k][0] <= s {continue}
		if k == len(iso.plain) {continue} // (behind the last area there is nothing encrypted)
		iv: [16]u8
		put_be32(iv[:], 12, s)
		sec := b[i * SECTOR:][:SECTOR]
		cbc_ctx(&iso.ecb, iv[:], sec, sec, false)
	}
}

// the disc's key: 32 hex digits (the content of a .dkey file). False: not a key, or not this disc's
iso_set_key :: proc(iso: ^Iso, text: string) -> bool {
	t := strings.trim_space(text)
	if len(t) != 32 {return false}
	k, e := hex.decode(transmute([]u8)t, context.temp_allocator)
	if e != nil {return false}
	aes.init_ecb(&iso.ecb, k)
	iso.has_key = true
	b: [SECTOR]u8
	if iso_read(iso, i64(iso.eboot), b[:]) && string(b[:4]) == "SCE\x00" {return true}
	iso.has_key = false
	aes.reset_ecb(&iso.ecb)
	return false
}

@(private)
Entry :: struct {
	name:         string,
	sector, size: u32,
	at:           i64, // of its directory record, in the file
	dir:          bool,
}

@(private)
list_dir :: proc(iso: ^Iso, sector, size: u32, wide: bool) -> (l: [dynamic]Entry, ok: bool) {
	l = make([dynamic]Entry, context.temp_allocator)
	if size == 0 || size > 16 << 20 {return}
	b := make([]u8, (int(size) + SECTOR - 1) / SECTOR * SECTOR, context.temp_allocator)
	read_raw(iso, i64(sector), b) or_return
	for o := 0; o + 33 < len(b); {
		n := int(b[o])
		if n == 0 {o = (o / SECTOR + 1) * SECTOR; continue}
		if n < 34 || o + n > len(b) || 33 + int(b[o + 32]) > n {return}
		raw := b[o + 33:][:int(b[o + 32])]
		e := Entry{sector = le32(b, o + 2), size = le32(b, o + 10), at = i64(sector) * SECTOR + i64(o), dir = b[o + 25] & 2 != 0}
		if len(raw) == 1 && raw[0] < 2 {o += n; continue} // (itself, its parent)
		nm := make([dynamic]u8, context.temp_allocator)
		if wide {for i := 1; i < len(raw); i += 2 {append(&nm, raw[i])}} else {append(&nm, ..raw)}
		e.name = strings.trim_suffix(string(nm[:]), ";1")
		append(&l, e)
		o += n
	}
	return l, true
}

@(private)
find_eboot :: proc(iso: ^Iso) -> string {
	NO :: "There is no game program (PS3_GAME/USRDIR/EBOOT.BIN) in this ISO."
	next := u64(iso.size / SECTOR)
	for v in 16 ..< 32 {
		b: [SECTOR]u8
		if !read_raw(iso, i64(v), b[:]) || string(b[1:6]) != "CD001" || b[0] == 255 {break}
		if b[0] != 1 && b[0] != 2 {continue}
		wide := b[0] == 2
		sector, size := le32(b[:], 158), le32(b[:], 166)
		found: Entry
		for part, i in ([3]string{"PS3_GAME", "USRDIR", "EBOOT.BIN"}) {
			l, ok := list_dir(iso, sector, size, wide)
			hit := false
			if ok {for e in l {if strings.equal_fold(e.name, part) && e.dir == (i < 2) {found, hit = e, true}}}
			if !hit {return NO}
			sector, size = found.sector, found.size
		}
		if len(iso.records) > 0 && (iso.eboot != found.sector || iso.eboot_len != found.size) {return "This ISO's two file lists do not agree. Please use an unmodified ISO."}
		iso.eboot, iso.eboot_len = found.sector, found.size
		append(&iso.records, found.at)
		// what comes behind the program: the nearest start of any other file or folder
		root := [2]u32{le32(b[:], 158), le32(b[:], 166)}
		if !nearest(iso, root, wide, 0, &next) {return "The file list of this ISO is damaged."}
	}
	if len(iso.records) == 0 {return NO}
	if iso.eboot_len < 1 << 16 || iso.eboot_len > 64 << 20 {return NO}
	iso.room = i64(next - u64(iso.eboot)) * SECTOR
	b: [SECTOR]u8
	if !read_raw(iso, i64(iso.eboot), b[:]) {return "This ISO is incomplete."}
	iso.encrypted = string(b[:4]) != "SCE\x00"
	return ""
}

@(private)
nearest :: proc(iso: ^Iso, dir: [2]u32, wide: bool, depth: int, next: ^u64) -> bool {
	if depth > 12 {return false}
	l := list_dir(iso, dir[0], dir[1], wide) or_return
	for e in l {
		if e.sector > iso.eboot && u64(e.sector) < next^ {next^ = u64(e.sector)}
		if e.dir {nearest(iso, {e.sector, e.size}, wide, depth + 1, next) or_return}
	}
	return true
}

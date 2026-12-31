// The whole job: the player's ISO -> a new, patched, decrypted ISO. The original is only ever read; the new one is written as NAME.part and gets
// its name once everything has been read back and compared.
package fix

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"

Options :: struct {
	iso, out, keys: string,
	disc_key:       string, // hex, only for an encrypted ISO
	fps:            int, // 30, 60
	res:            int, // 576, 720: the 3D scene's lines
	set:            Settings,
	eboot_only:     bool, // `out` is the patched EBOOT.BIN, not an ISO
	patches:        [2][2][]u8, // for 576, 720; of each for 30, 60
}

Progress :: struct {
	step:   int, // STEPS
	part:   f32, // 0 .. 1, of the copying
	cancel: bool,
}

STEPS := [?]string{"Reading the ISO", "Unpacking the game's program", "Patching", "Writing the new ISO", "Checking the new ISO"}

@(private)
at_step :: proc(p: ^Progress, n: int) {sync.atomic_store(&p.step, n); sync.atomic_store(&p.part, 0)}

run_job :: proc(o: ^Options, p: ^Progress) -> (err: string) {
	at_step(p, 0)
	iso: Iso
	defer iso_close(&iso)
	iso, err = iso_open(o.iso)
	if err != "" {return}
	if iso.bare && !o.eboot_only {return "That is not an ISO: only a patched EBOOT.BIN can be made from it."}
	if iso.encrypted && !iso_set_key(&iso, o.disc_key) {
		return "This ISO is encrypted. It needs its disc key (32 hex digits, or a .dkey file)." if strings.trim_space(o.disc_key) == "" else "The disc key does not fit this ISO."
	}
	if os.exists(o.out) {return "A file with that name exists already. Please choose another name for the new one."}
	keys: Keys
	defer free_keys(&keys)
	keys, err = load_keys(o.keys)
	if err != "" {return}

	at_step(p, 1)
	old := make([]u8, (int(iso.eboot_len) + SECTOR - 1) / SECTOR * SECTOR)
	defer delete(old)
	if !iso_read(&iso, i64(iso.eboot), old) {return "The ISO could not be read."}
	s: Self
	defer free_self(&s)
	s, err = unpack_self(old[:iso.eboot_len], &keys)
	if err != "" {return}
	patch, ok := read_patch(o.patches[1 if o.res == 720 else 0][1 if o.fps == 60 else 0])
	if !ok {return "This build of WhitePS3Fix has no patch inside."}
	if !fits(&patch, s.elf) {return fmt.tprintf("This game or version is not supported (disc %s). It has to be an unmodified Final Fantasy XIII, the American or the European version 1.00.", iso.id)}

	at_step(p, 2)
	elf, pok := apply_patch(&patch, s.elf, o.set)
	if !pok {return "The patch could not be applied."}
	defer delete(elf)
	new: []u8
	new, err = pack_self(&s, elf, &keys)
	if err != "" {return}
	defer delete(new)
	{ // what was packed has to come out again
		c: Self
		defer free_self(&c)
		c, err = unpack_self(new, &keys)
		if err != "" || !same_program(c.elf, elf) {return "The new program did not pass its check."}
	}
	if o.eboot_only {return write_eboot(o.out, new, p)}
	if i64(len(new)) > iso.room {return "The new program does not fit into this ISO."}
	area := make([]u8, (max(len(new), len(old)) + SECTOR - 1) / SECTOR * SECTOR) // (behind it zeros: nothing of the old one stays)
	defer delete(area)
	copy(area, new)

	at_step(p, 3)
	if free, known := disk_free(folder_of(o.out)); known && i64(free) < iso.size + 64 << 20 {
		return fmt.tprintf("Not enough free space: the new ISO needs %.1f GB, %.1f GB are free there.", f64(iso.size) / (1 << 30), f64(free) / (1 << 30))
	}
	tmp := strings.concatenate({o.out, ".part"})
	defer delete(tmp)
	f, e := os.open(tmp, {.Read, .Write, .Create, .Trunc})
	if e != nil {return "The new ISO could not be created in that folder."}
	done := false
	defer if !done {os.close(f); os.remove(tmp)}
	WRITE :: "The new ISO could not be written. Is the disk full, or formatted as FAT32 (which cannot hold files over 4 GB)?"
	put :: proc(f: ^os.File, b: []u8, at: i64) -> bool {
		b, at := b, at
		for len(b) > 0 {
			n, e := os.write_at(f, b, at)
			if n <= 0 || (e != nil && n < len(b)) {return false}
			b = b[n:]
			at += i64(n)
		}
		return true
	}
	buf := make([]u8, 8 << 20)
	defer delete(buf)
	for at := i64(0); at < iso.size; at += i64(len(buf)) {
		if sync.atomic_load(&p.cancel) {return "Cancelled."}
		b := buf[:min(i64(len(buf)), iso.size - at)]
		if !iso_read(&iso, at / SECTOR, b) {return "The ISO could not be read to its end."}
		overlay(&iso, b, at, area, u32(len(new)))
		if !put(f, b, at) {return WRITE}
		sync.atomic_store(&p.part, f32(f64(at + i64(len(b))) / f64(iso.size)))
	}
	if os.sync(f) != nil {return WRITE}

	at_step(p, 4)
	os.close(f)
	{ // the finished file, opened as a player's ISO would be
		c: Iso
		c, err = iso_open(tmp)
		defer iso_close(&c)
		back := make([]u8, len(area))
		defer delete(back)
		if err != "" || c.encrypted || c.size != iso.size || c.eboot != iso.eboot || int(c.eboot_len) != len(new) || !iso_read(&c, i64(c.eboot), back) || !slice.equal(back, area) {
			os.remove(tmp)
			done = true
			return "The new ISO did not pass its check. Is the disk all right?"
		}
	}
	done = true
	if os.exists(o.out) || os.rename(tmp, o.out) != nil {return fmt.tprintf("The new ISO is finished, but could not be renamed. It is: %s", tmp)}
	return ""
}

@(private)
write_eboot :: proc(out: string, new: []u8, p: ^Progress) -> string {
	at_step(p, 3)
	dir := folder_of(out)
	if !os.exists(dir) && os.mkdir_all(dir) != nil {return "The folder for the new EBOOT.BIN could not be made."}
	tmp := strings.concatenate({out, ".part"}, context.temp_allocator)
	if os.write_entire_file(tmp, new) != nil {os.remove(tmp); return "The new EBOOT.BIN could not be written."}
	at_step(p, 4)
	back, e := os.read_entire_file(tmp, context.allocator)
	defer delete(back)
	if e != nil || !slice.equal(back, new) {os.remove(tmp); return "The new EBOOT.BIN did not pass its check. Is the disk all right?"}
	if os.exists(out) || os.rename(tmp, out) != nil {os.remove(tmp); return "The new EBOOT.BIN could not be given its name."}
	return ""
}

// puts the new program and its length over a piece of the image that starts at `at`
@(private)
overlay :: proc(iso: ^Iso, b: []u8, at: i64, area: []u8, length: u32) {
	lay :: proc(b: []u8, at: i64, src: []u8, to: i64) {
		lo, hi := max(at, to), min(at + i64(len(b)), to + i64(len(src)))
		if lo < hi {copy(b[lo - at:hi - at], src[lo - to:hi - to])}
	}
	lay(b, at, area, i64(iso.eboot) * SECTOR)
	n: [8]u8 // (ISO 9660 keeps numbers in both byte orders)
	put_le32(n[:], 0, length)
	put_be32(n[:], 4, length)
	for r in iso.records {lay(b, at, n[:], r + 10)}
}

folder_of :: proc(path: string) -> string {
	i := strings.last_index_any(path, "/\\")
	return "." if i < 0 else path[:i + 1]
}

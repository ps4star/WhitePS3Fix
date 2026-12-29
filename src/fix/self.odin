// EBOOT.BIN, a "SELF": an ELF program in up to a dozen sections, each packed (zlib), hashed (HMAC-SHA1) and encrypted (AES-CTR), with a
// signed header. unpack_self gives the ELF back; pack_self makes a new file of the same form around a changed ELF: same header fields, same
// key revision, every hash, the encryption and the signature made anew.
package fix

import "core:compress/deflate"
import "core:crypto/aes"
import "core:crypto/hash"
import "core:crypto/hmac"
import "core:slice"

Self :: struct {
	file:       []u8, // (not owned)
	key:        ^Key,
	meta_at:    int, // the encrypted key block (64 bytes), the section table behind it
	header_len: int,
	info:       [64]u8, // the key block, decrypted
	meta:       []u8, // the section table, decrypted
	sections:   int,
	keys_at:    int, // in meta
	elf:        []u8,
}

@(private)
Section :: struct {
	off, size:                                 u64,
	type, index, hashed, sha, enc, key, iv, comp: u32,
}

@(private)
get_section :: proc(meta: []u8, i: int) -> (s: Section) {
	b := meta[32 + 48 * i:]
	return {be64(b, 0), be64(b, 8), be32(b, 16), be32(b, 20), be32(b, 24), be32(b, 28), be32(b, 32), be32(b, 36), be32(b, 40), be32(b, 44)}
}
@(private)
put_section :: proc(meta: []u8, i: int, s: Section) {b := meta[32 + 48 * i:]; put_be64(b, 0, s.off); put_be64(b, 8, s.size)}

@(private)
cbc :: proc(key, iv, dst, src: []u8, encrypt: bool) { // (one after the other: only for small blocks and single sectors)
	c: aes.Context_ECB
	aes.init_ecb(&c, key)
	defer aes.reset_ecb(&c)
	cbc_ctx(&c, iv, dst, src, encrypt)
}
@(private)
cbc_ctx :: proc(c: ^aes.Context_ECB, iv, dst, src: []u8, encrypt: bool) {
	prev, cur: [16]u8
	copy(prev[:], iv)
	for i := 0; i + 16 <= len(src); i += 16 {
		copy(cur[:], src[i:i + 16])
		if encrypt {
			for &v, k in cur {v ~= prev[k]}
			aes.encrypt_ecb(c, dst[i:i + 16], cur[:])
			copy(prev[:], dst[i:i + 16])
		} else {
			o: [16]u8
			aes.decrypt_ecb(c, o[:], cur[:])
			for k in 0 ..< 16 {dst[i + k] = o[k] ~ prev[k]}
			prev = cur
		}
	}
}
@(private)
ctr :: proc(key, iv, dst, src: []u8) {
	c: aes.Context_CTR
	aes.init_ctr(&c, key, iv)
	aes.xor_bytes_ctr(&c, dst, src)
	aes.reset_ctr(&c)
}

// The error text is for the user. The result's elf and meta are the caller's (free_self)
unpack_self :: proc(file: []u8, keys: ^Keys) -> (s: Self, err: string) {
	BAD :: "The game's program (EBOOT.BIN) in this ISO is damaged."
	if len(file) < 0x400 || string(file[:4]) != "SCE\x00" {return s, "The game's program (EBOOT.BIN) is not in the PS3's format."}
	s.file = file
	rev := be16(file, 8)
	if rev & 0x8000 != 0 {return s, "This ISO's EBOOT.BIN is a debug build. Please use an unmodified ISO."}
	s.key = find_key(keys, rev)
	if s.key == nil {return s, "The keys file has no key for this EBOOT.BIN's revision. A complete keys file is needed."}
	s.meta_at = 0x20 + int(be32(file, 12))
	hl := be64(file, 16)
	if hl > u64(len(file)) || s.meta_at + 64 + 32 > int(hl) || hl > 1 << 20 {return s, BAD}
	s.header_len = int(hl)
	cbc(s.key.erk, s.key.riv, s.info[:], file[s.meta_at:][:64], false)
	for i in 0 ..< 16 {if s.info[16 + i] != 0 || s.info[48 + i] != 0 {return s, "The keys do not fit: the key for this revision in the keys file is wrong."}}
	s.meta = make([]u8, s.header_len - s.meta_at - 64)
	ctr(s.info[:16], s.info[32:48], s.meta, file[s.meta_at + 64:s.header_len])
	s.sections = int(be32(s.meta, 12))
	nk := int(be32(s.meta, 16))
	s.keys_at = 32 + 48 * s.sections
	if s.sections < 1 || s.sections > 64 || nk > 1024 || s.keys_at + 16 * nk > len(s.meta) {return s, BAD}
	elf_size, eh, ph := be64(file, 24), be64(file, 0x30), be64(file, 0x38)
	if elf_size < 64 || elf_size > 256 << 20 || sub(file, eh, 64) == nil {return s, BAD}
	n := u64(be16(file, int(eh) + 0x38))
	if sub(file, ph, 56 * n) == nil {return s, BAD}
	for i in 0 ..< int(n) { // (a rebuilt file's ELF can be longer than its header says)
		p := file[int(ph) + 56 * i:]
		off, size := be64(p, 8), be64(p, 32)
		if off > 256 << 20 || size > 256 << 20 {return s, BAD}
		elf_size = max(elf_size, off + size)
	}
	s.elf = make([]u8, int(elf_size))
	copy(s.elf, file[int(eh):][:64])
	po := be64(s.elf, 0x20)
	dst, src := sub(s.elf, po, 56 * n), sub(file, ph, 56 * n)
	if dst == nil || src == nil {return s, BAD}
	copy(dst, src)
	for i in 0 ..< s.sections {
		x := get_section(s.meta, i)
		if x.type != 1 && x.type != 2 {continue}
		d := sub(file, x.off, x.size)
		if d == nil || (x.enc == 3 && (int(x.key) >= nk || int(x.iv) >= nk)) {return s, BAD}
		plain := make([]u8, len(d))
		defer delete(plain)
		if x.enc == 3 {ctr(s.meta[s.keys_at + 16 * int(x.key):][:16], s.meta[s.keys_at + 16 * int(x.iv):][:16], plain, d)} else {copy(plain, d)}
		if int(x.sha) + 6 > nk {return s, BAD}
		h: [20]u8
		hmac.sum(.Insecure_SHA1, h[:], plain, s.meta[s.keys_at + 16 * (int(x.sha) + 2):][:64])
		if x.type == 2 && !slice.equal(h[:], s.meta[s.keys_at + 16 * int(x.sha):][:20]) {return s, BAD} // (the section list's, type 1, is not right in the original either)
		to: []u8
		if x.type == 2 {
			if u64(x.index) >= n {return s, BAD}
			p := s.elf[int(po) + 56 * int(x.index):]
			to = sub(s.elf, be64(p, 8), be64(p, 32))
		} else {
			to = sub(s.elf, be64(s.elf, 0x28), x.size)
		}
		if to == nil {return s, BAD}
		if x.comp == 2 {
			buf: [dynamic]u8
			defer delete(buf)
			if e := deflate.decompress_zlib(&buf, plain, len(to)); e != nil || len(buf) != len(to) {return s, BAD}
			copy(to, buf[:])
		} else {
			if len(plain) != len(to) {return s, BAD}
			copy(to, plain)
		}
	}
	return s, ""
}

free_self :: proc(s: ^Self) {delete(s.meta); delete(s.elf); s^ = {}}

pack_self :: proc(s: ^Self, elf: []u8, keys: ^Keys) -> (out: []u8, err: string) {
	ODD :: "This EBOOT.BIN is built in an unexpected way and cannot be rebuilt."
	if !s.key.can_sign {return nil, "The keys file has no complete signing key (pub, priv, ctype) for this revision."}
	f := s.file
	hdr := slice.clone(f[:s.meta_at])
	defer delete(hdr)
	meta := slice.clone(s.meta)
	defer delete(meta)
	eo, ne := be64(elf, 0x20), int(be16(elf, 0x38))
	ph, seg := int(be64(f, 0x38)), int(be64(f, 0x48))
	if ne != int(be16(s.elf, 0x38)) || ph + 56 * ne > len(hdr) || seg + 32 * ne > len(hdr) {return nil, ODD}
	copy(hdr[ph:], elf[int(eo):][:56 * ne])
	body: [dynamic]u8
	resize(&body, s.header_len)
	order := make([]int, s.sections)
	defer delete(order)
	for &v, i in order {v = i}
	ctx := meta
	context.user_ptr = &ctx
	slice.stable_sort_by(order, proc(a, b: int) -> bool {m := (^[]u8)(context.user_ptr)^; return get_section(m, a).off < get_section(m, b).off})
	for i in order {
		x := get_section(meta, i)
		plain := sub(f, x.off, x.size)
		packed: [dynamic]u8
		defer delete(packed)
		if x.type == 2 {
			p := elf[int(eo) + 56 * int(x.index):]
			plain = sub(elf, be64(p, 8), be64(p, 32))
			if x.comp == 2 {
				if deflate.compress_zlib(&packed, plain, .Best) != nil {delete(body); return nil, ODD}
				plain = packed[:]
			}
		} else if x.type == 1 {
			plain = sub(elf, be64(elf, 0x28), x.size)
		}
		if plain == nil && x.size != 0 {delete(body); return nil, ODD}
		for len(body) & 15 != 0 {append(&body, 0)}
		old := x.off
		oldsize := x.size
		x.off, x.size = u64(len(body)), u64(len(plain))
		mk := meta[s.keys_at:]
		hmac.sum(.Insecure_SHA1, mk[16 * int(x.sha):][:20], plain, mk[16 * (int(x.sha) + 2):][:64])
		at := len(body)
		resize(&body, at + len(plain))
		if x.enc == 3 {if len(plain) > 0 {ctr(mk[16 * int(x.key):][:16], mk[16 * int(x.iv):][:16], body[at:], plain)}} else {copy(body[at:], plain)}
		put_section(meta, i, x)
		switch x.type {
		case 2:
			put_be64(hdr, seg + 32 * int(x.index), x.off)
			put_be64(hdr, seg + 32 * int(x.index) + 8, x.size)
		case 1: put_be64(hdr, 0x40, x.off)
		case 3: // (the version record says where it is, too)
			v := int(be64(f, 0x50))
			if v + 0x30 > len(hdr) || be64(f, v + 0x20) != old || be64(f, v + 0x28) != oldsize {delete(body); return nil, ODD}
			put_be64(hdr, v + 0x20, x.off)
		}
	}
	// the ELF's digest in the control information
	o, end := int(be64(f, 0x58)), int(be64(f, 0x58)) + int(be64(f, 0x60))
	for o + 16 <= end && end <= len(hdr) {
		t, z := be32(f, o), int(be32(f, o + 4))
		if z < 16 {break}
		if t == 2 && z >= 56 {hash.hash_bytes_to_buffer(.Insecure_SHA1, elf, hdr[o + 36:][:20])}
		o += z
	}
	// (the header's ELF size, at 24, stays the original's also when the ELF is longer: the form that is proven on the console)
	// signed: everything up to the signature, before its encryption
	sl := int(be32(meta, 4)) if be32(meta, 0) == 0 else 0
	m := sl - s.meta_at - 64
	if m < 32 || m + 42 > len(meta) {delete(body); return nil, ODD}
	c: hash.Context
	hash.init(&c, .Insecure_SHA1)
	hash.update(&c, hdr)
	hash.update(&c, s.info[:])
	hash.update(&c, meta[:m])
	d: [20]u8
	hash.final(&c, d[:])
	if !sign(s.key, keys.curves, d[:], meta[m:][:42]) {delete(body); return nil, "The signing keys (pub, priv, ctype, ldr_curves) do not fit together."}
	copy(body[:], hdr)
	cbc(s.key.erk, s.key.riv, body[s.meta_at:][:64], s.info[:], true)
	ctr(s.info[:16], s.info[32:48], body[s.meta_at + 64:s.header_len], meta)
	return body[:], ""
}

// the same header, the same list of segments, the same content in each (between them an ELF may hold what is never loaded)
same_program :: proc(a, b: []u8) -> bool {
	if len(a) < 64 || len(b) < 64 || !slice.equal(a[:64], b[:64]) {return false}
	at, n := be64(a, 0x20), int(be16(a, 0x38))
	x, y := sub(a, at, u64(56 * n)), sub(b, at, u64(56 * n))
	if x == nil || y == nil || !slice.equal(x, y) {return false}
	for i in 0 ..< n {
		off, size := be64(x, 56 * i + 8), be64(x, 56 * i + 32)
		p, q := sub(a, off, size), sub(b, off, size)
		if (size > 0 && (p == nil || q == nil)) || !slice.equal(p, q) {return false}
	}
	return true
}

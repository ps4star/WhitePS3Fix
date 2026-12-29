// A patch: how the changed program is made from the player's own original. It holds only what is new; everything of the game is copied from
// the original while patching. "WPF1", lengths and SHA-256 of both, where the settings block is, then steps: copy n bytes from place o of
// the original / n bytes of its own. Numbers: LEB128.
package fix

import "core:crypto/hash"
import "core:slice"

Patch :: struct {
	from_len, to_len:   int,
	from_hash, to_hash: []u8, // (to: with the settings as the patch brings them)
	settings:           int, // place in the new ELF: "WP3F", version, anti-aliasing, FPS counter, tests' switch (0), .., "3FPW"
	steps:              []u8,
}

Settings :: struct {
	aa:      int, // samples: 0, 2, 4
	counter: bool,
}

PATCH_HEAD :: 4 + 4 * 3 + 64

read_patch :: proc(b: []u8) -> (p: Patch, ok: bool) {
	if len(b) < PATCH_HEAD || string(b[:4]) != "WPF1" {return}
	p.from_len, p.to_len, p.settings = int(be32(b, 4)), int(be32(b, 8)), int(be32(b, 12))
	p.from_hash, p.to_hash, p.steps = b[16:48], b[48:80], b[80:]
	return p, true
}

fits :: proc(p: ^Patch, elf: []u8) -> bool {
	h: [32]u8
	return len(elf) == p.from_len && slice.equal(hash.hash_bytes_to_buffer(.SHA256, elf, h[:]), p.from_hash)
}

@(private)
num :: proc(b: ^[]u8) -> (v: int, ok: bool) {
	for sh := uint(0); sh < 35 && len(b^) > 0; sh += 7 {
		c := b[0]
		b^ = b[1:]
		v |= int(c & 127) << sh
		if c < 128 {return v, true}
	}
	return 0, false
}

apply_patch :: proc(p: ^Patch, elf: []u8, set: Settings) -> (out: []u8, ok: bool) {
	if !fits(p, elf) {return nil, false}
	o := make([]u8, p.to_len)
	defer if !ok {delete(o)}
	at := 0
	b := p.steps
	for at < len(o) {
		n := num(&b) or_return
		if n & 1 == 0 {
			from := num(&b) or_return
			src := sub(elf, u64(from), u64(n >> 1))
			if src == nil || n >> 1 > len(o) - at {return nil, false}
			copy(o[at:], src)
		} else {
			if n >> 1 > len(b) || n >> 1 > len(o) - at {return nil, false}
			copy(o[at:], b[:n >> 1])
			b = b[n >> 1:]
		}
		at += n >> 1
	}
	h: [32]u8
	if !slice.equal(hash.hash_bytes_to_buffer(.SHA256, o, h[:]), p.to_hash) {return nil, false}
	s := o[p.settings:]
	if p.settings + 32 > len(o) || be32(s, 0) != 0x57503346 || be32(s, 4) != 1 || be32(s, 16) != 0 || be32(s, 28) != 0x33465057 {return nil, false}
	put_be32(s, 8, 3 if set.aa == 4 else 2 if set.aa == 2 else 1)
	put_be32(s, 12, 1 if set.counter else 0)
	return o, true
}

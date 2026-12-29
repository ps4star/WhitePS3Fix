// mkpatch ORIGINAL.elf NEW.elf OUT.wpf: makes a patch (src/fix/patch.odin). For the maintainer: needs both programs.
package mkpatch

import "../../src/fix"
import "core:crypto/hash"
import "core:fmt"
import "core:os"
import "core:slice"

put_num :: proc(o: ^[dynamic]u8, v: int) {
	v := v
	for v > 127 {append(o, u8(v) | 128); v >>= 7}
	append(o, u8(v))
}

main :: proc() {
	if len(os.args) != 4 {fmt.eprintln("mkpatch ORIGINAL.elf NEW.elf OUT.wpf"); os.exit(2)}
	a, e1 := os.read_entire_file(os.args[1], context.allocator)
	b, e2 := os.read_entire_file(os.args[2], context.allocator)
	if e1 != nil || e2 != nil {fmt.eprintln("cannot read"); os.exit(1)}
	W :: 32
	at := make(map[[W]u8]int)
	for i := 0; i + W <= len(a); i += W {
		k := (^[W]u8)(raw_data(a[i:]))^
		if slice.all_of(k[:], 0) {continue}
		if k not_in at {at[k] = i}
	}
	set := -1
	for i := 0; i + 32 <= len(b); i += 4 {if fix.be32(b, i) == 0x57503346 && fix.be32(b, i + 28) == 0x33465057 {assert(set < 0, "two settings blocks"); set = i}}
	assert(set > 0, "no settings block")
	out: [dynamic]u8
	append(&out, "WPF1")
	resize(&out, fix.PATCH_HEAD)
	fix.put_be32(out[:], 4, u32(len(a)))
	fix.put_be32(out[:], 8, u32(len(b)))
	fix.put_be32(out[:], 12, u32(set))
	hash.hash_bytes_to_buffer(.SHA256, a, out[16:48])
	hash.hash_bytes_to_buffer(.SHA256, b, out[48:80])
	same :: proc(a, b: []u8, i, j: int) -> int {n := 0; for i >= 0 && i + n < len(a) && j + n < len(b) && a[i + n] == b[j + n] {n += 1}; return n}
	own := 0
	lit := 0
	copies := 0
	flush :: proc(out: ^[dynamic]u8, b: []u8, lit, i: int, own: ^int) {if i > lit {put_num(out, (i - lit) << 1 | 1); append(out, ..b[lit:i]); own^ += i - lit}}
	shift := 0
	for i := 0; i < len(b); {
		from, n := i, same(a, b, i, i)
		if m := same(a, b, i + shift, i); m > n {from, n = i + shift, m}
		if n < 12 && i + W <= len(b) {
			if q, ok := at[(^[W]u8)(raw_data(b[i:]))^]; ok {if m := same(a, b, q, i); m > n {from, n = q, m}}
		}
		if n >= 12 || n == len(b) - i {
			flush(&out, b, lit, i, &own)
			put_num(&out, n << 1)
			put_num(&out, from)
			shift = from - i
			i += n
			lit = i
			copies += 1
		} else {i += 1}
	}
	flush(&out, b, lit, len(b), &own)
	p, ok := fix.read_patch(out[:])
	r, rok := fix.apply_patch(&p, a, {4, false})
	if !ok || !rok || !slice.equal(r, b) {fmt.eprintln("the patch does not give the new program back"); os.exit(1)}
	if os.write_entire_file(os.args[3], out[:]) != nil {fmt.eprintln("cannot write"); os.exit(1)}
	fmt.printfln("%s: %d bytes, %d of them new, %d pieces of the original; settings at %x", os.args[3], len(out), own, copies, set)
}

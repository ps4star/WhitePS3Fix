// The console's keys. This program contains none: they come from a file the user picks, in the widely used format of
// scetool ("keys": sections [name] with type=, revision=, self_type=, erk=, riv=, pub=, priv=, ctype=), and from the
// file "ldr_curves" beside it (64 curves of 121 bytes, inverted or not).
package fix

import "core:encoding/hex"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

Key :: struct {
	revision:           u16,
	erk, riv:           []u8, // unpack the program file's header
	pub, priv:          []u8, // its signature
	curve:              int,
	can_sign, complete: bool,
}

Keys :: struct {
	list:   [dynamic]Key,
	curves: []u8,
}

load_keys :: proc(path: string, allocator := context.allocator) -> (k: Keys, err: string) {
	context.allocator = allocator
	data, e := os.read_entire_file(path, allocator)
	if e != nil {return k, "The keys file could not be read."}
	if len(data) > 1 << 20 {return k, "That is not a keys file (it is far too big)."}
	k.list = make([dynamic]Key)
	cur: map[string]string
	flush :: proc(k: ^Keys, m: ^map[string]string) {
		defer clear(m)
		if !strings.equal_fold(m["type"], "SELF") || !strings.equal_fold(m["self_type"], "APP") {return}
		unhex :: proc(s: string, n: int) -> []u8 {
			if len(s) != 2 * n {return nil}
			b, e := hex.decode(transmute([]u8)s)
			return b if e == nil else nil
		}
		x: Key
		rev, ok := strconv.parse_uint(m["revision"], 16)
		if !ok || rev > 0x7fff {return}
		x.revision = u16(rev)
		x.erk, x.riv, x.pub, x.priv = unhex(m["erk"], 32), unhex(m["riv"], 16), unhex(m["pub"], 40), unhex(m["priv"], 21)
		c, cok := strconv.parse_uint(m["ctype"], 16)
		x.curve = int(c)
		x.complete = x.erk != nil && x.riv != nil
		x.can_sign = x.complete && x.priv != nil && x.pub != nil && cok && c < 64
		if x.complete {append(&k.list, x)}
	}
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		l := strings.trim_space(line)
		if len(l) == 0 || l[0] == '#' {continue}
		if l[0] == '[' {flush(&k, &cur); continue}
		i := strings.index_byte(l, '=')
		if i > 0 {cur[strings.to_lower(strings.trim_space(l[:i]))] = strings.trim_space(l[i + 1:])}
	}
	flush(&k, &cur)
	if len(k.list) == 0 {return k, "No keys for game programs (type=SELF, self_type=APP) in that file."}
	dir := filepath.dir(path)
	cp, _ := filepath.join({dir, "ldr_curves"})
	c, ce := os.read_entire_file(cp, allocator)
	if ce != nil || len(c) < 121 {return k, "The file \"ldr_curves\" is missing: it has to be in the same folder as the keys file."}
	k.curves = c
	return k, ""
}

find_key :: proc(k: ^Keys, revision: u16) -> ^Key {
	for &x in k.list {if x.revision == revision {return &x}}
	return nil
}

free_keys :: proc(k: ^Keys) { // (wiped, then given back)
	for x in k.list {for b in ([4][]u8{x.erk, x.riv, x.pub, x.priv}) {for &v in b {v = 0}; delete(b)}}
	delete(k.list)
	delete(k.curves)
	k^ = {}
}

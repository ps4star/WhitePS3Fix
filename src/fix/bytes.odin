package fix

import "core:encoding/endian"

be16 :: proc(b: []u8, at: int) -> u16 {return endian.unchecked_get_u16be(b[at:][:2])}
be32 :: proc(b: []u8, at: int) -> u32 {return endian.unchecked_get_u32be(b[at:][:4])}
be64 :: proc(b: []u8, at: int) -> u64 {return endian.unchecked_get_u64be(b[at:][:8])}
le32 :: proc(b: []u8, at: int) -> u32 {return endian.unchecked_get_u32le(b[at:][:4])}
put_be16 :: proc(b: []u8, at: int, v: u16) {endian.unchecked_put_u16be(b[at:][:2], v)}
put_be32 :: proc(b: []u8, at: int, v: u32) {endian.unchecked_put_u32be(b[at:][:4], v)}
put_be64 :: proc(b: []u8, at: int, v: u64) {endian.unchecked_put_u64be(b[at:][:8], v)}
put_le32 :: proc(b: []u8, at: int, v: u32) {endian.unchecked_put_u32le(b[at:][:4], v)}

// a range of b, or nil when it does not lie inside (file contents are never trusted)
sub :: proc(b: []u8, off, size: u64) -> []u8 {
	if off > u64(len(b)) || size > u64(len(b)) - off {return nil}
	return b[int(off):][:int(size)]
}

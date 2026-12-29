// The signature of a PS3 program file: ECDSA over the console's 160-bit curves (y^2 = x^3 + ax + b mod p, order N of 161 bits).
package fix

import "core:crypto"
import "core:math/big"

@(private)
Curve :: struct {
	p, a, b, n: big.Int,
	gx, gy:     big.Int,
}
@(private)
Point :: struct {
	x, y: big.Int,
	inf:  bool,
}

@(private)
from_bytes :: proc(d: ^big.Int, b: []u8) {big.int_from_bytes_big(d, b)}

// curve number `type` of ldr_curves: p 20, a 20, b 20, N 21, G 20 + 20 bytes; the file keeps them inverted or not
@(private)
load_curve :: proc(c: ^Curve, file: []u8, type: int) -> bool {
	if (type + 1) * 121 > len(file) {return false}
	d: [121]u8
	copy(d[:], file[type * 121:][:121])
	for _ in 0 ..< 2 {
		from_bytes(&c.p, d[0:20]); from_bytes(&c.a, d[20:40]); from_bytes(&c.b, d[40:60]); from_bytes(&c.n, d[60:81]); from_bytes(&c.gx, d[81:101]); from_bytes(&c.gy, d[101:121])
		if on_curve(c, &c.gx, &c.gy) {return true}
		for &v in d {v = ~v}
	}
	return false
}

@(private)
on_curve :: proc(c: ^Curve, x, y: ^big.Int) -> bool {
	l, r, t: big.Int
	defer big.destroy(&l, &r, &t)
	if z, _ := big.is_zero(&c.p); z {return false}
	if e, _ := big.is_even(&c.p); e {return false}
	big.int_mulmod(&l, y, y, &c.p)
	big.int_mulmod(&r, x, x, &c.p)
	big.int_addmod(&r, &r, &c.a, &c.p)
	big.int_mulmod(&r, &r, x, &c.p)
	big.int_addmod(&r, &r, &c.b, &c.p)
	eq, _ := big.equals(&l, &r)
	return eq
}

@(private)
point_copy :: proc(d, s: ^Point) {big.copy(&d.x, &s.x); big.copy(&d.y, &s.y); d.inf = s.inf}

// d = p + q (d may be one of them)
@(private)
point_add :: proc(c: ^Curve, d, p, q: ^Point) {
	if p.inf {if d != q {point_copy(d, q)}; return}
	if q.inf {if d != p {point_copy(d, p)}; return}
	l, t, u, x: big.Int
	defer big.destroy(&l, &t, &u, &x)
	same_x, _ := big.equals(&p.x, &q.x)
	if same_x {
		big.int_addmod(&t, &p.y, &q.y, &c.p)
		if z, _ := big.is_zero(&t); z {d.inf = true; return}
		big.int_mulmod(&u, &p.x, &p.x, &c.p) // l = (3x^2 + a) / 2y
		big.int_addmod(&l, &u, &u, &c.p)
		big.int_addmod(&l, &l, &u, &c.p)
		big.int_addmod(&l, &l, &c.a, &c.p)
	} else {
		big.int_submod(&t, &q.x, &p.x, &c.p) // l = (y2 - y1) / (x2 - x1)
		big.int_submod(&l, &q.y, &p.y, &c.p)
	}
	big.internal_invmod(&u, &t, &c.p)
	big.int_mulmod(&l, &l, &u, &c.p)
	big.int_mulmod(&x, &l, &l, &c.p)
	big.int_submod(&x, &x, &p.x, &c.p)
	big.int_submod(&x, &x, &q.x, &c.p)
	big.int_submod(&t, &p.x, &x, &c.p)
	big.int_mulmod(&t, &t, &l, &c.p)
	big.int_submod(&t, &t, &p.y, &c.p)
	big.copy(&d.x, &x)
	big.copy(&d.y, &t)
	d.inf = false
}

@(private)
point_mul :: proc(c: ^Curve, d: ^Point, k: ^big.Int, p: ^Point) {
	r := Point{inf = true}
	b: Point
	point_copy(&b, p)
	n, _ := big.count_bits(k)
	for i in 0 ..< n {
		if v, _ := big.int_bitfield_extract(k, i, 1); v != 0 {point_add(c, &r, &r, &b)}
		point_add(c, &b, &b, &b)
	}
	point_copy(d, &r)
	big.destroy(&r.x, &r.y, &b.x, &b.y)
}

// the signature of a SHA-1: R and S, 21 bytes each. Checked against the public key before it is given back
sign :: proc(k: ^Key, curves: []u8, digest: []u8, out: []u8) -> bool {
	c: Curve
	defer big.destroy(&c.p, &c.a, &c.b, &c.n, &c.gx, &c.gy)
	if !k.can_sign || !load_curve(&c, curves, k.curve) {return false}
	g, q: Point
	z, d, e, r, s, t: big.Int
	defer big.destroy(&g.x, &g.y, &q.x, &q.y, &z, &d, &e, &r, &s, &t)
	big.copy(&g.x, &c.gx)
	big.copy(&g.y, &c.gy)
	from_bytes(&z, digest)
	from_bytes(&d, k.priv)
	for _ in 0 ..< 8 {
		rnd: [32]u8
		crypto.rand_bytes(rnd[:])
		from_bytes(&t, rnd[:])
		big.int_mod(&e, &t, &c.n)
		if zero, _ := big.is_zero(&e); zero {continue}
		point_mul(&c, &q, &e, &g)
		big.int_mod(&r, &q.x, &c.n)
		if zero, _ := big.is_zero(&r); zero || q.inf {continue}
		big.int_mulmod(&s, &r, &d, &c.n) // s = (z + r d) / e
		big.int_addmod(&s, &s, &z, &c.n)
		big.internal_invmod(&t, &e, &c.n)
		big.int_mulmod(&s, &s, &t, &c.n)
		if zero, _ := big.is_zero(&s); zero {continue}
		for &v in out[:42] {v = 0}
		big.int_to_bytes_big(&r, out[pad21(&r):21])
		big.int_to_bytes_big(&s, out[21 + pad21(&s):42])
		return verify(k, &c, digest, out)
	}
	return false
}

@(private)
pad21 :: proc(v: ^big.Int) -> int {n, _ := big.int_to_bytes_size(v); return 21 - n}

@(private)
verify :: proc(k: ^Key, c: ^Curve, digest, sig: []u8) -> bool {
	g, q, u, v: Point
	z, r, s, w, t: big.Int
	defer big.destroy(&g.x, &g.y, &q.x, &q.y, &u.x, &u.y, &v.x, &v.y, &z, &r, &s, &w, &t)
	big.copy(&g.x, &c.gx)
	big.copy(&g.y, &c.gy)
	from_bytes(&q.x, k.pub[:20])
	from_bytes(&q.y, k.pub[20:])
	if !on_curve(c, &q.x, &q.y) {return false}
	from_bytes(&z, digest)
	from_bytes(&r, sig[:21])
	from_bytes(&s, sig[21:42])
	big.internal_invmod(&w, &s, &c.n)
	big.int_mulmod(&t, &z, &w, &c.n)
	point_mul(c, &u, &t, &g)
	big.int_mulmod(&t, &r, &w, &c.n)
	point_mul(c, &v, &t, &q)
	point_add(c, &u, &u, &v)
	if u.inf {return false}
	big.int_mod(&t, &u.x, &c.n)
	eq, _ := big.equals(&t, &r)
	return eq
}

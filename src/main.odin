// WhitePS3Fix: makes a patched copy of the player's own Final Fantasy XIII (PlayStation 3) ISO. Started without arguments: the window (gui.odin).
package main

import "core:fmt"
import "core:os"
import "core:strings"
import "fix"

VERSION :: #config(VERSION, "dev")

PATCHES := [2][2][]u8 { // by resolution (576p, 720p) and frame rate (30, 60)
	{#load("../patches/ffxiii_en_100_576p_30.wpf"), #load("../patches/ffxiii_en_100_576p_60.wpf")},
	{#load("../patches/ffxiii_en_100_720p_30.wpf"), #load("../patches/ffxiii_en_100_720p_60.wpf")},
}

USAGE :: `WhitePS3Fix GAME.iso NEW.iso --keys FILE [options]     (without arguments: the window)
  GAME.iso can also be an EBOOT.BIN or the folder of an unpacked game, with --eboot
  --keys FILE       the PS3 keys file (scetool's "keys"; "ldr_curves" beside it)
  --fps 30|60       the frame rate (60)
  --res 576|720     the 3D scene's resolution: 1024x576, or 1280x720 as in the original (576)
  --aa off|2|4      anti-aliasing; 4 = as in the original (4)
  --counter         show an FPS counter
  --eboot           write only the patched EBOOT.BIN (the one file that changes), not an ISO: WhitePS3Fix GAME.iso EBOOT.BIN --eboot ..
  --disc-key KEY    for an encrypted ISO: 32 hex digits, or a .dkey file`

main :: proc() {
	if len(os.args) > 1 {os.exit(command_line(os.args[1:]))}
	gui()
}

command_line :: proc(args: []string) -> int {
	o := fix.Options{fps = 60, res = 576, set = {aa = 4}, patches = PATCHES}
	bad := false
	for i := 0; i < len(args); i += 1 {
		a := args[i]
		value := i + 1 < len(args) ? args[i + 1] : ""
		switch a {
		case "--keys": o.keys = value; i += 1
		case "--fps": o.fps = 30 if value == "30" else 60; bad |= value != "30" && value != "60"; i += 1
		case "--res": o.res = 720 if value == "720" else 576; bad |= value != "576" && value != "720"; i += 1
		case "--aa":
			switch value {
			case "off", "0": o.set.aa = 0
			case "2": o.set.aa = 2
			case "4": o.set.aa = 4
			case: bad = true
			}
			i += 1
		case "--counter": o.set.counter = true
		case "--eboot": o.eboot_only = true
		case "--disc-key": o.disc_key = disc_key_text(value); i += 1
		case:
			if strings.has_prefix(a, "-") {bad = true} else if o.iso == "" {o.iso = a} else if o.out == "" {o.out = a} else {bad = true}
		}
	}
	out := console()
	if bad || o.iso == "" || o.out == "" || o.keys == "" {fmt.fprintln(out, USAGE); return 2}
	p: fix.Progress
	err := fix.run_job(&o, &p)
	if err != "" {fmt.fprintln(out, "Error:", err); return 1}
	fmt.fprintln(out, "Done:", o.out)
	return 0
}

// a disc key as typed, or what a .dkey file holds
disc_key_text :: proc(s: string) -> string {
	t := strings.trim_space(s)
	if strings.has_suffix(strings.to_lower(t, context.temp_allocator), ".dkey") {
		if b, e := os.read_entire_file(t, context.allocator); e == nil && len(b) < 4096 {
			for f in strings.fields(string(b), context.temp_allocator) {if len(f) == 32 {return strings.clone(f)}}
		}
	}
	return t
}

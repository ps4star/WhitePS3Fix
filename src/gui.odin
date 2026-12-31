// The window: one page, drawn with raylib so that it is the same on Windows, macOS and Linux. The look follows WhiteRecompLauncher (frosted
// blue glass, white cards, one blue accent). The work itself is done by fix.run_job on a thread of its own.
package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import "fix"
import rl "vendor:raylib"

W :: 780
H :: 712

TEXT :: rl.Color{27, 27, 27, 255}
DIM :: rl.Color{96, 96, 96, 255}
FAINT :: rl.Color{150, 150, 150, 255}
CARD :: rl.Color{251, 251, 251, 225}
CARD_BORDER :: rl.Color{255, 255, 255, 255}
BTN :: rl.Color{253, 253, 253, 255}
BTN_HOT :: rl.Color{244, 244, 244, 255}
BTN_BORDER :: rl.Color{205, 205, 205, 255}
OFF :: rl.Color{238, 238, 238, 255}
ACCENT :: rl.Color{0, 95, 184, 255}
ACCENT_HOT :: rl.Color{25, 110, 191, 255}
ACCENT_OFF :: rl.Color{170, 182, 196, 255}
GOOD :: rl.Color{15, 123, 15, 255}
BAD :: rl.Color{196, 43, 28, 255}

Field :: enum {None, Iso, Disc_Key, Keys, Out}

App :: struct {
	text:     [Field]strings.Builder,
	focus:    Field,
	all:      bool, // the focused field's text is selected as a whole
	fps:      int,
	res:      int, // 576, 720
	aa:       int,
	counter:  bool,
	only:     int, // what to create: 0 a patched ISO, 1 only EBOOT.BIN (UPDATE, a game update for the disc, is shown but cannot be chosen yet)
	// what the chosen ISO is
	iso_ok:   bool,
	iso_enc:  bool,
	iso_bare: bool, // an EBOOT.BIN, or the folder of an unpacked game, instead of an ISO
	iso_note: string,
	out_auto: bool, // the new ISO's name follows the choices until the user picks one
	// the job
	job:      ^thread.Thread,
	opt:      fix.Options,
	prog:     fix.Progress,
	err:      string,
	finished: bool, // the last job is over; err says how
	result:   string,
	// fonts
	font:     [3]rl.Font,
}
SIZES := [3]f32{14, 16, 28}

UPDATE :: 2

app: App

gui :: proc() {
	rl.SetTraceLogLevel(.ERROR)
	rl.SetConfigFlags({.MSAA_4X_HINT, .WINDOW_HIGHDPI, .VSYNC_HINT})
	rl.InitWindow(W, H, "WhitePS3Fix")
	if !rl.IsWindowReady() {fmt.eprintln("No window could be opened (OpenGL 3.3 is needed). The command line works without one:\n" + USAGE); os.exit(1)}
	defer rl.CloseWindow()
	rl.SetExitKey(.KEY_NULL)
	rl.SetTargetFPS(60)
	scale := max(rl.GetWindowScaleDPI().x, 1)
	points: [dynamic]rune
	for c in rune(32) ..< 0x250 {append(&points, c)}
	for &f, i in app.font {
		f = rl.LoadFontFromMemory(".ttf", raw_data(FONT), i32(len(FONT)), i32(SIZES[i] * scale + 0.5), raw_data(points), i32(len(points)))
		rl.SetTextureFilter(f.texture, .BILINEAR)
	}
	delete(points)
	app.fps, app.res, app.aa, app.out_auto = 60, 576, 4, true
	load_settings()
	when SHOT != "" {if SHOT_ISO != "" {set(.Iso, SHOT_ISO)}}
	bg := background(scale)
	defer rl.UnloadRenderTexture(bg)
	frame := 0
	for {
		if rl.WindowShouldClose() {
			if app.job == nil {break}
			sync.atomic_store(&app.prog.cancel, true) // (first the unfinished file is removed, then the window closes)
			thread.join(app.job)
			break
		}
		events()
		rl.BeginDrawing()
		rl.ClearBackground({143, 190, 241, 255})
		rl.DrawTexturePro(bg.texture, {0, 0, f32(bg.texture.width), -f32(bg.texture.height)}, {0, 0, W, H}, {}, 0, rl.WHITE)
		page()
		rl.EndDrawing()
		when SHOT != "" {
			if SHOT_RUN && frame == 3 {start()}
			if frame == 5 {shoot()}
			if frame > 6 && app.job == nil {idle += 1; if idle == 3 {rl.TakeScreenshot("end_" + SHOT); break}}
		}
		frame += 1
		if app.job == nil && !dialog_open() && frame > 3 && SHOT == "" {rl.EnableEventWaiting()} else {rl.DisableEventWaiting()} // (nothing moves: nothing is drawn)
		free_all(context.temp_allocator)
	}
	save_settings()
}

SHOT :: #config(SHOT, "") // (tests: a picture of the window)
SHOT_ISO :: #config(SHOT_ISO, "")
SHOT_RUN :: #config(SHOT_RUN, false)
when SHOT != "" {
	shoot :: proc() {rl.TakeScreenshot(SHOT)}
	idle := 0
}

// the frosted glass of WhiteRecompLauncher's window (launcher/bg.fs), drawn once; without shaders a plain gradient
background :: proc(scale: f32) -> rl.RenderTexture2D {
	w, h := i32(W * scale), i32(H * scale)
	t := rl.LoadRenderTexture(w, h)
	s := rl.LoadShaderFromMemory(nil, #load("../assets/background.fs", cstring))
	ok := rl.IsShaderValid(s)
	res := [2]f32{f32(w), f32(h)}
	sc := scale
	if ok {
		rl.SetShaderValue(s, rl.GetShaderLocation(s, "res"), &res, .VEC2)
		rl.SetShaderValue(s, rl.GetShaderLocation(s, "scale"), &sc, .FLOAT)
	}
	rl.BeginTextureMode(t)
	if ok {rl.BeginShaderMode(s)}
	rl.DrawRectangleGradientV(0, 0, w, h, {194, 221, 251, 255}, {112, 166, 232, 255})
	if ok {rl.EndShaderMode()}
	rl.EndTextureMode()
	rl.UnloadShader(s)
	return t
}

FONT :: #load("../assets/font.ttf")

// ---- drawing ----

label :: proc(s: string, x, y: f32, c := TEXT, size := 1) {
	rl.DrawTextEx(app.font[size], strings.clone_to_cstring(s, context.temp_allocator), {x, y}, SIZES[size], 0.25, c)
}
width :: proc(s: string, size := 1) -> f32 {return rl.MeasureTextEx(app.font[size], strings.clone_to_cstring(s, context.temp_allocator), SIZES[size], 0.25).x}

box :: proc(r: rl.Rectangle, fill, border: rl.Color, radius: f32 = 5) {
	round := clamp(2 * radius / min(r.width, r.height), 0, 1)
	rl.DrawRectangleRounded(r, round, 8, border)
	rl.DrawRectangleRounded({r.x + 1, r.y + 1, r.width - 2, r.height - 2}, round, 8, fill)
}
card :: proc(r: rl.Rectangle) {
	for k in 1 ..= 4 {rl.DrawRectangleRounded({r.x - f32(k), r.y - f32(k) + 2, r.width + 2 * f32(k), r.height + 2 * f32(k)}, 0.05, 8, {0, 30, 80, 6})}
	rl.DrawRectangleRounded(r, 0.04, 8, CARD)
}
inside :: proc(r: rl.Rectangle) -> bool {return !dialog_open() && rl.CheckCollisionPointRec(rl.GetMousePosition(), r)}
clicked :: proc(r: rl.Rectangle) -> bool {return inside(r) && rl.IsMouseButtonPressed(.LEFT)}

button :: proc(r: rl.Rectangle, s: string, active := true, accent := false) -> bool {
	hot := active && inside(r)
	switch {
	case accent: box(r, !active ? ACCENT_OFF : hot ? ACCENT_HOT : ACCENT, !active ? ACCENT_OFF : ACCENT)
	case: box(r, !active ? OFF : hot ? BTN_HOT : BTN, BTN_BORDER)
	}
	label(s, r.x + (r.width - width(s)) / 2, r.y + (r.height - SIZES[1]) / 2, accent ? rl.WHITE : active ? TEXT : FAINT)
	return active && clicked(r)
}

// one of a few choices, side by side; `never`: one that is only shown (greyed out)
choice :: proc(x, y: f32, names: []string, values: []int, cur: ^int, usable: bool, never := -1) -> (changed: bool) {
	x := x
	for n, i in names {
		active := usable && values[i] != never
		r := rl.Rectangle{x, y, max(84, width(n) + 32), 32}
		on := cur^ == values[i]
		if on {box(r, active ? ACCENT : ACCENT_OFF, active ? ACCENT : ACCENT_OFF)} else {box(r, !active ? OFF : inside(r) ? BTN_HOT : BTN, BTN_BORDER)}
		label(n, r.x + (r.width - width(n)) / 2, r.y + 8, on ? rl.WHITE : active ? TEXT : FAINT)
		if active && !on && clicked(r) {cur^ = values[i]; changed = true}
		x += r.width + 6
	}
	return
}

toggle :: proc(x, y: f32, on: ^bool, active: bool) {
	r := rl.Rectangle{x, y, 44, 22}
	c := !active ? ACCENT_OFF : on^ ? ACCENT : rl.Color{140, 140, 140, 255}
	rl.DrawRectangleRounded(r, 1, 12, c)
	if !on^ {rl.DrawRectangleRounded({r.x + 1.5, r.y + 1.5, r.width - 3, r.height - 3}, 1, 12, BTN)}
	rl.DrawCircleV({x + (on^ ? 33 : 11), y + 11}, 7, on^ ? rl.WHITE : c)
	label(on^ ? "On" : "Off", x + 54, y + 3, active ? TEXT : FAINT)
	if active && clicked({x, y, 90, 22}) {on^ = !on^}
}

field :: proc(f: Field, name, hint: string, y: f32, active: bool) {
	label(name, 44, y + 8, active ? TEXT : FAINT)
	r := rl.Rectangle{190, y, 432, 32}
	focus := app.focus == f && active
	box(r, active ? rl.WHITE : OFF, focus ? ACCENT : BTN_BORDER)
	s := strings.to_string(app.text[f])
	if clicked(r) && active {app.focus, app.all = f, true}
	rl.BeginScissorMode(i32(r.x) + 6, i32(r.y), i32(r.width) - 12, i32(r.height))
	if s == "" && !focus {
		label(hint, r.x + 10, y + 9, FAINT, 0)
	} else {
		w := width(s)
		x := min(r.x + 10, r.x + r.width - 14 - w) // (a long path: its end is what matters)
		if focus && app.all && s != "" {rl.DrawRectangleRec({x - 1, y + 6, w + 2, 20}, {0, 95, 184, 60})}
		label(s, x, y + 8, active ? TEXT : FAINT)
		if focus {rl.DrawRectangleRec({x + w + 1, y + 7, 1.5, 18}, TEXT)}
	}
	rl.EndScissorMode()
	if button({634, y, 102, 32}, f == .Out ? "Change..." : "Browse...", active) {
		app.focus = .None
		dialog_start(f, s)
	}
}

CREATE_NOTE := [2]string {
	"Ready to play; as big as your ISO. Yours is not changed.",
	"The one file that changes (8 MB). Put it in PS3_GAME/USRDIR of the game's folder.",
}

page :: proc() {
	busy := app.job != nil
	label("WhitePS3Fix", 28, 18, rl.Color{10, 40, 84, 255}, 2)
	label("Patches your own Final Fantasy XIII ISO for the PlayStation 3", 30, 50, rl.Color{24, 58, 104, 255})
	label(VERSION, W - 28 - width(VERSION, 0), 26, rl.Color{24, 58, 104, 255}, 0)

	card({24, 80, W - 48, 326})
	field(.Iso, "Game", "Choose the ISO or EBOOT.BIN, or drop it or the game's folder here", 98, !busy)
	label(app.iso_note != "" ? app.iso_note : "American or European version. Decrypted ISOs work as they are, encrypted ones need their disc key.", 192, 134, app.iso_note == "" ? DIM : app.iso_ok ? GOOD : BAD, 0)
	field(.Disc_Key, "Disc key", app.iso_enc ? "32 hex digits, or choose the .dkey file" : "Only needed for an encrypted ISO", 162, !busy && app.iso_enc)
	field(.Keys, "PS3 keys", "The file named \"keys\"", 210, !busy)
	label("Your keys file (scetool format), with \"ldr_curves\" beside it. They unpack and re-sign the game's program.", 192, 246, DIM, 0)
	label("Create", 44, 286, busy ? FAINT : TEXT)
	c := choice(190, 278, {"A patched ISO", "Only EBOOT.BIN", "Fake Update"}, {0, 1, UPDATE}, &app.only, !busy && !app.iso_bare, UPDATE)
	label("(not available yet)", 522, 287, FAINT, 0)
	label(CREATE_NOTE[app.only], 192, 314, DIM, 0)
	field(.Out, "Save as", app.only == 1 ? "The new EBOOT.BIN" : "The new ISO", 342, !busy)

	card({24, 420, W - 48, 186})
	label("Frame rate", 44, 442, busy ? FAINT : TEXT)
	c |= choice(190, 434, {"30 FPS (Vanilla)", "60 FPS"}, {30, 60}, &app.fps, !busy)
	label(app.fps == 60 ? "Twice the original's. A target, not a\npromise: heavy scenes still drop below it." : "The original's rate, but held\nmore steadily.", 484, 433, DIM, 0)
	label("Resolution", 44, 486, busy ? FAINT : TEXT)
	c |= choice(190, 478, {"576p", "720p (Vanilla)"}, {576, 720}, &app.res, !busy)
	label(app.res == 576 ? "The 3D scene at 1024x576: far less work.\nMenus and the HUD stay as they are." : app.fps == 60 ? "The original's 1280x720. Too much for a\nsteady 60 FPS in many places." : "The original's 1280x720.", 484, 477, DIM, 0)
	label("Anti-aliasing", 44, 530, busy ? FAINT : TEXT)
	c |= choice(190, 522, {"Off", "2x", "4x (Vanilla)"}, {0, 2, 4}, &app.aa, !busy)
	label("Fewer samples leave more headroom\nfor a steady frame rate.", 484, 521, DIM, 0)
	label("FPS counter", 44, 572, busy ? FAINT : TEXT)
	toggle(190, 570, &app.counter, !busy)
	if c {app.finished = false; name_out()}

	// the job
	y: f32 = 638
	if busy {
		n := sync.atomic_load(&app.prog.step)
		part := sync.atomic_load(&app.prog.part)
		s := fix.STEPS[n]
		if n == 3 {s = fmt.tprintf("%s: %d%%", s, int(part * 100))}
		label(s, 30, y - 6, rl.Color{10, 40, 84, 255})
		bar := rl.Rectangle{30, y + 20, 500, 8}
		rl.DrawRectangleRounded(bar, 1, 8, {255, 255, 255, 150})
		rl.DrawRectangleRounded({bar.x, bar.y, max(8, bar.width * (n < 3 ? 0.01 * f32(n + 1) : n == 3 ? 0.03 + 0.95 * part : 0.99)), bar.height}, 1, 8, ACCENT)
		if button({W - 24 - 190, y - 6, 190, 40}, sync.atomic_load(&app.prog.cancel) ? "Stopping..." : "Cancel", !sync.atomic_load(&app.prog.cancel)) {sync.atomic_store(&app.prog.cancel, true)}
		if thread.is_done(app.job) {
			thread.destroy(app.job)
			app.job = nil
			app.finished = true
			look_at_iso()
		}
	} else {
		if app.finished {
			if app.err == "" {paragraph(app.opt.eboot_only ? "Done. The patched EBOOT.BIN is ready:" : "Done. The patched ISO is ready:", app.result, 30, y - 8, 520, GOOD)} else {paragraph(app.err, "", 30, y - 8, 520, BAD)}
		}
		ready := app.iso_ok && (!app.iso_enc || strings.builder_len(app.text[.Disc_Key]) > 0) && strings.builder_len(app.text[.Keys]) > 0 && strings.builder_len(app.text[.Out]) > 0
		if button({W - 24 - 190, y - 6, 190, 40}, app.only == 1 ? "Create EBOOT.BIN" : "Create Patched ISO", ready, true) {start()}
	}
}

// text broken into lines; `second` below it, dim
paragraph :: proc(s, second: string, x, y, w: f32, c: rl.Color) {
	y := y
	put :: proc(s: string, x, y, w: f32, c: rl.Color) -> f32 {
		y := y
		line := ""
		for word in strings.fields(s, context.temp_allocator) {
			t := line == "" ? word : strings.concatenate({line, " ", word}, context.temp_allocator)
			if line != "" && width(t, 0) > w {label(line, x, y, c, 0); y += 18; line = word} else {line = t}
		}
		label(line, x, y, c, 0)
		return y + 18
	}
	y = put(s, x, y, w, c)
	if second != "" {put(second, x, y, w, rl.Color{24, 58, 104, 255})}
}

// ---- input ----

set :: proc(f: Field, s: string) {
	strings.builder_reset(&app.text[f])
	strings.write_string(&app.text[f], s)
	switch f {
	case .Iso: app.finished = false; look_at_iso(); name_out()
	case .Out: app.out_auto = false
	case .None, .Disc_Key, .Keys:
	}
}

events :: proc() {
	if f, path, ok := dialog_result(); ok {
		set(f, f == .Disc_Key ? disc_key_text(path) : path)
		delete(path)
	}
	if app.job != nil {return}
	if rl.IsFileDropped() {
		l := rl.LoadDroppedFiles()
		for i in 0 ..< int(l.count) {
			p := string(l.paths[i])
			low := strings.to_lower(p, context.temp_allocator)
			switch {
			case strings.has_suffix(low, ".iso"), strings.has_suffix(low, "eboot.bin"), os.is_dir(p): set(.Iso, p)
			case strings.has_suffix(low, ".dkey"): set(.Disc_Key, disc_key_text(p))
			case filepath.base(low) == "keys": set(.Keys, p)
			}
		}
		rl.UnloadDroppedFiles(l)
	}
	if rl.IsMouseButtonPressed(.LEFT) {app.focus = .None} // (a field that is hit takes it again)
	if app.focus == .None {return}
	b := &app.text[app.focus]
	changed := false
	ctrl := rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL) || rl.IsKeyDown(.LEFT_SUPER) || rl.IsKeyDown(.RIGHT_SUPER)
	wipe :: proc(b: ^strings.Builder) {if app.all {strings.builder_reset(b); app.all = false}}
	for r := rl.GetCharPressed(); r != 0; r = rl.GetCharPressed() {
		if ctrl && !rl.IsKeyDown(.RIGHT_ALT) {continue}
		wipe(b)
		strings.write_rune(b, r)
		changed = true
	}
	if rl.IsKeyPressed(.BACKSPACE) || rl.IsKeyPressedRepeat(.BACKSPACE) || rl.IsKeyPressed(.DELETE) {
		if app.all {wipe(b)} else {strings.pop_rune(b)}
		changed = true
	}
	if ctrl && rl.IsKeyPressed(.A) {app.all = true}
	if ctrl && rl.IsKeyPressed(.C) {rl.SetClipboardText(strings.clone_to_cstring(strings.to_string(b^), context.temp_allocator))}
	if ctrl && rl.IsKeyPressed(.V) {
		if t := rl.GetClipboardText(); t != nil {
			wipe(b)
			line := strings.trim(string(t), " \t\r\n\"")
			if i := strings.index_any(line, "\r\n"); i >= 0 {line = line[:i]}
			strings.write_string(b, line)
			changed = true
		}
	}
	if rl.IsKeyPressed(.LEFT) || rl.IsKeyPressed(.RIGHT) || rl.IsKeyPressed(.END) {app.all = false}
	if rl.IsKeyPressed(.ENTER) || rl.IsKeyPressed(.ESCAPE) {app.focus = .None}
	if changed {
		app.finished = false
		#partial switch app.focus {
		case .Iso: look_at_iso(); name_out()
		case .Out: app.out_auto = false
		}
	}
}

look_at_iso :: proc() {
	p := strings.to_string(app.text[.Iso])
	app.iso_ok, app.iso_enc, app.iso_bare, app.iso_note = false, false, false, ""
	if p == "" || !(os.is_file(p) || os.is_dir(p)) {if p != "" {app.iso_note = "There is no such file or folder."}; return}
	iso, err := fix.iso_open(p)
	defer fix.iso_close(&iso)
	if err != "" {app.iso_note = err; return}
	app.iso_ok, app.iso_enc, app.iso_bare = true, iso.encrypted, iso.bare
	if iso.bare {app.only = 1; app.iso_note = "An unpacked game: its EBOOT.BIN gets patched, into a new file." if iso.folder else "An EBOOT.BIN."; return}
	app.iso_note = "Encrypted PS3 ISO: please add its disc key." if iso.encrypted else "Decrypted PS3 ISO."
}

// a name for the new ISO beside the old one
name_out :: proc() {
	p := strings.to_string(app.text[.Iso])
	if !app.out_auto || p == "" || !app.iso_ok {return}
	stem := p[:len(p) - 4] if len(p) > 4 && strings.equal_fold(p[len(p) - 4:], ".iso") else p
	aa := app.aa == 0 ? "no AA" : fmt.tprintf("%dx AA", app.aa)
	b := &app.text[.Out]
	beside := outside_game(p)
	for n in 1 ..< 100 {
		strings.builder_reset(b)
		if app.only == 1 { // (it has to be called EBOOT.BIN: in a folder that says what it is)
			fmt.sbprintf(b, "%sWhitePS3Fix %d FPS, %dp, %s%s%cEBOOT.BIN", beside, app.fps, app.res, aa, n == 1 ? "" : fmt.tprintf(" (%d)", n), filepath.SEPARATOR)
			if !os.exists(strings.to_string(b^)) {break}
			continue
		}
		fmt.sbprintf(b, "%s [WhitePS3Fix %d FPS, %dp, %s]%s.iso", stem, app.fps, app.res, aa, n == 1 ? "" : fmt.tprintf(" (%d)", n))
		if !os.exists(strings.to_string(b^)) {break}
	}
}

// where a new EBOOT.BIN goes: beside the ISO; for an unpacked game beside its folder, so that nothing is added to the game itself
outside_game :: proc(path: string) -> string {
	p := path if os.is_dir(path) else fix.folder_of(path)
	d := strings.trim_right(p, "/\\")
	inside := os.is_dir(path)
	for name in ([2]string{"USRDIR", "PS3_GAME"}) {
		if !strings.equal_fold(filepath.base(d), name) {continue}
		d = strings.trim_right(fix.folder_of(d), "/\\")
		inside = true
	}
	if !inside {return p}
	up := fix.folder_of(d)
	if d != "" && up != "." {return up}
	return p if strings.has_suffix(p, "/") || strings.has_suffix(p, "\\") else fmt.tprintf("%s%c", p, filepath.SEPARATOR) // (a drive's top folder has nothing beside it)
}

start :: proc() {
	app.focus = .None
	name_out() // (the last one's name may be taken by now)
	delete(app.result)
	delete(app.opt.iso); delete(app.opt.keys); delete(app.opt.disc_key)
	text :: proc(f: Field) -> string {return strings.clone(strings.trim_space(strings.to_string(app.text[f])))}
	app.result = text(.Out)
	app.opt = {iso = text(.Iso), out = app.result, keys = text(.Keys), disc_key = text(.Disc_Key), fps = app.fps, res = app.res, set = {app.aa, app.counter}, eboot_only = app.only == 1, patches = PATCHES}
	app.prog = {}
	app.finished = false
	delete(app.err)
	app.err = ""
	app.job = thread.create_and_start(proc() {
		e := fix.run_job(&app.opt, &app.prog)
		app.err = strings.clone(e)
		free_all(context.temp_allocator)
	}, context)
}

// ---- remembered between starts: where the keys are, and the choices (never the keys themselves, never a disc key) ----

settings_path :: proc() -> string {
	d, e := os.user_config_dir(context.temp_allocator)
	if e != nil {return ""}
	p, _ := filepath.join({d, "WhitePS3Fix", "settings.txt"}, context.temp_allocator)
	return p
}
load_settings :: proc() {
	p := settings_path()
	if p == "" {return}
	b, e := os.read_entire_file(p, context.temp_allocator)
	if e != nil {return}
	t := string(b)
	for l in strings.split_lines_iterator(&t) {
		i := strings.index_byte(l, '=')
		if i < 0 {continue}
		v := l[i + 1:]
		switch l[:i] {
		case "keys": if os.is_file(v) {set(.Keys, v)}
		case "fps": app.fps = 30 if v == "30" else 60
		case "res": app.res = 720 if v == "720" else 576
		case "aa": app.aa = 0 if v == "0" else 2 if v == "2" else 4
		case "counter": app.counter = v == "1"
		case "only": app.only = 1 if v == "1" else 0
		}
	}
}
save_settings :: proc() {
	p := settings_path()
	if p == "" {return}
	os.mkdir_all(filepath.dir(p))
	s := fmt.tprintf("keys=%s\nfps=%d\nres=%d\naa=%d\ncounter=%d\nonly=%d\n", strings.to_string(app.text[.Keys]), app.fps, app.res, app.aa, int(app.counter), app.only)
	_ = os.write_entire_file(p, transmute([]u8)s)
}

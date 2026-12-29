package main

import "core:strings"
import win "core:sys/windows"

dialog_run :: proc(f: Field, start: string) -> string {
	buf: [4096]u16
	if f == .Out {
		w := win.utf8_to_utf16(start, context.temp_allocator)
		if len(w) < len(buf) {copy(buf[:], w)}
	}
	filter: string
	#partial switch f {
	case .Iso: filter = "PS3 ISO or EBOOT.BIN\x00*.iso;EBOOT.BIN\x00All files\x00*.*\x00\x00"
	case .Out: filter = app.only == 1 ? "EBOOT.BIN\x00*.BIN\x00\x00" : "PS3 ISO (*.iso)\x00*.iso\x00\x00"
	case .Disc_Key: filter = "Disc key (*.dkey)\x00*.dkey;*.txt\x00All files\x00*.*\x00\x00"
	case: filter = "All files\x00*.*\x00\x00"
	}
	o := win.OPENFILENAMEW {
		lStructSize = size_of(win.OPENFILENAMEW),
		lpstrFile   = &buf[0],
		nMaxFile    = len(buf),
		lpstrTitle  = win.utf8_to_wstring(dialog_title(f), context.temp_allocator),
		lpstrFilter = cstring16(raw_data(win.utf8_to_utf16(filter, context.temp_allocator))),
		lpstrDefExt = win.utf8_to_wstring(app.only == 1 ? "BIN" : "iso", context.temp_allocator) if f == .Out else nil,
		Flags       = win.OFN_NOCHANGEDIR | win.OFN_EXPLORER | (win.OFN_PATHMUSTEXIST if f == .Out else win.OFN_FILEMUSTEXIST),
	}
	ok := win.GetSaveFileNameW(&o) if f == .Out else win.GetOpenFileNameW(&o)
	if !ok {return ""}
	s, _ := win.wstring_to_utf8(cstring16(&buf[0]), -1, context.temp_allocator)
	return strings.clone(s)
}

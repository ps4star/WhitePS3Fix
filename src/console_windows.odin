package main

import "core:os"
import win "core:sys/windows"

// The Windows version is a program with a window, so it has no console of its own: started from one, its texts go there
console :: proc() -> ^os.File {
	if h := win.GetStdHandle(win.STD_OUTPUT_HANDLE); h != nil && h != win.INVALID_HANDLE_VALUE {return os.stdout}
	if win.AttachConsole(~win.DWORD(0)) {
		if f, e := os.open("CONOUT$", {.Write}); e == nil {return f}
	}
	return os.stdout
}

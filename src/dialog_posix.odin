#+build linux, darwin
package main

import "core:os"
import "core:strings"

// macOS: the Finder's, through AppleScript. Linux: the desktop's, through zenity, kdialog or yad; with none of them a path can be typed or the file dropped
dialog_run :: proc(f: Field, start: string) -> string {
	title := dialog_title(f)
	when ODIN_OS == .Darwin {
		q :: proc(s: string) -> string { // (text inside AppleScript quotes)
			a, _ := strings.replace_all(s, "\\", "\\\\", context.temp_allocator)
			b, _ := strings.replace_all(a, "\"", "\\\"", context.temp_allocator)
			return b
		}
		cut := strings.last_index_byte(start, '/') + 1
		folder, name := start[:cut], start[cut:]
		script := strings.concatenate({"POSIX path of (choose file with prompt \"", q(title), "\")"}, context.temp_allocator)
		if f == .Out {
			at := folder == "" ? "" : strings.concatenate({" default location POSIX file \"", q(folder), "\""}, context.temp_allocator)
			script = strings.concatenate({"POSIX path of (choose file name with prompt \"", q(title), "\" default name \"", q(name), "\"", at, ")"}, context.temp_allocator)
		}
		p, _ := ask({"osascript", "-e", script})
		return p
	} else {
		save := f == .Out
		list := [3][]string {
			save ? {"zenity", "--file-selection", "--save", "--title", title, "--filename", start} : {"zenity", "--file-selection", "--title", title},
			save ? {"kdialog", "--title", title, "--getsavefilename", start} : {"kdialog", "--title", title, "--getopenfilename", "."},
			save ? {"yad", "--file", "--save", "--title", title, "--filename", start} : {"yad", "--file", "--title", title},
		}
		for c in list {if p, there := ask(c); there {return p}}
		return ""
	}
}

@(private = "file")
ask :: proc(command: []string) -> (path: string, there: bool) {
	st, out, _, e := os.process_exec({command = command}, context.temp_allocator)
	if e != nil {return "", false}
	if st.exit_code != 0 {return "", true}
	return strings.clone(strings.trim_right(string(out), "\r\n")), true
}

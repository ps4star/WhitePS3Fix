// The system's own "choose a file" window, on a thread of its own (ours goes on being drawn). dialog_run is the system's part.
package main

import "core:strings"
import "core:sync"
import "core:thread"

@(private = "file")
Dialog :: struct {
	t:            ^thread.Thread,
	field:        Field,
	start:        string,
	path:         string,
	done:         bool,
}
@(private = "file")
dlg: Dialog

dialog_open :: proc() -> bool {return dlg.t != nil}

dialog_start :: proc(f: Field, start: string) {
	if dlg.t != nil {return}
	dlg = {field = f, start = strings.clone(start)}
	dlg.t = thread.create_and_start(proc() {
		dlg.path = dialog_run(dlg.field, dlg.start)
		free_all(context.temp_allocator)
		sync.atomic_store(&dlg.done, true)
	}, context)
}

// ok: something was chosen (the path is the caller's)
dialog_result :: proc() -> (f: Field, path: string, ok: bool) {
	if dlg.t == nil || !sync.atomic_load(&dlg.done) {return}
	thread.join(dlg.t)
	thread.destroy(dlg.t)
	f, path = dlg.field, dlg.path
	delete(dlg.start)
	dlg = {}
	return f, path, path != ""
}

dialog_title :: proc(f: Field) -> string {
	switch f {
	case .Iso: return "Choose your Final Fantasy XIII ISO"
	case .Disc_Key: return "Choose the disc key (.dkey)"
	case .Keys: return "Choose your PS3 keys file"
	case .Out: return app.only == 1 ? "Save the patched EBOOT.BIN as" : "Save the patched ISO as"
	case .None:
	}
	return ""
}

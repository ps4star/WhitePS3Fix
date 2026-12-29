#+build linux, darwin
package main

import "core:os"

console :: proc() -> ^os.File {return os.stdout}

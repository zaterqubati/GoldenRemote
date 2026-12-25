package main

import (
	"os/exec"
	"path/filepath"
	"strconv"
	"syscall"
	"unsafe"
)

const devBuild = false

func tell(s string) {
	t, _ := syscall.UTF16PtrFromString(s)
	c, _ := syscall.UTF16PtrFromString("Golden Remote")
	syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(t)), uintptr(unsafe.Pointer(c)), 0x30|0x100000|0x80000) // warning icon, right to left
}

func command(path, args string) *exec.Cmd {
	c := exec.Command(path)
	c.Dir = filepath.Dir(path)
	c.SysProcAttr = &syscall.SysProcAttr{CmdLine: `"` + path + `" ` + args}
	return c
}

// stop closes the program and everything it started.
func stop(c *exec.Cmd) {
	k := exec.Command("taskkill", "/f", "/t", "/pid", strconv.Itoa(c.Process.Pid))
	k.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	k.Run()
}

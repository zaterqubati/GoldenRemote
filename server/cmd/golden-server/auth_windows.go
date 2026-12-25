package main

import (
	"syscall"
	"unsafe"
)

const authName = "windows"

var (
	logonUser   = syscall.NewLazyDLL("advapi32.dll").NewProc("LogonUserW")
	closeHandle = syscall.NewLazyDLL("kernel32.dll").NewProc("CloseHandle")
)

// checkPassword asks Windows itself, so lockout and password policies of the server apply.
func checkPassword(user, password string) bool {
	u, e1 := syscall.UTF16PtrFromString(user)
	d, e2 := syscall.UTF16PtrFromString(".")
	p, e3 := syscall.UTF16PtrFromString(password)
	if e1 != nil || e2 != nil || e3 != nil || password == "" {
		return false
	}
	var h uintptr
	r, _, _ := logonUser.Call(uintptr(unsafe.Pointer(u)), uintptr(unsafe.Pointer(d)), uintptr(unsafe.Pointer(p)), 3, 0, uintptr(unsafe.Pointer(&h)))
	if r == 0 {
		return false
	}
	closeHandle.Call(h)
	return true
}

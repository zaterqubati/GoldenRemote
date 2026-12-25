//go:build !windows

package main

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
	"syscall"
)

const devBuild = true

func tell(s string) { fmt.Fprintln(os.Stderr, "MESSAGE:", s) }
func command(path, args string) *exec.Cmd {
	c := exec.Command(path, strings.Fields(args)...)
	c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	return c
}
func stop(c *exec.Cmd) { syscall.Kill(-c.Process.Pid, syscall.SIGTERM) }

// golden-launcher: the only program published in Windows. It runs inside the employee's session, trades the
// one-time ticket for the program to start, and stays until that program closes.
package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"time"
)

var base = "http://127.0.0.1:8445"

type start struct{ Path, Args, Folder, ID, App, Key string }

func call(path string, v any) (*http.Response, error) {
	b, _ := json.Marshal(v)
	r, err := http.Post(base+path, "application/json", bytes.NewReader(b))
	if err == nil && r.StatusCode != 200 {
		r.Body.Close()
		if r.StatusCode == 403 {
			return nil, errRefused
		}
		return nil, errors.New(r.Status)
	}
	return r, err
}

var errRefused = errors.New("refused")

func main() {
	if v := os.Getenv("GOLDEN_LOCAL"); v != "" && devBuild {
		base = v
	}
	if len(os.Args) != 2 || os.Args[1] == "" {
		tell("افتح البرنامج من أيقونته في Golden Remote.")
		os.Exit(2)
	}
	u, err := user.Current()
	if err != nil {
		tell("تعذر التعرف على حسابك في Windows.")
		os.Exit(2)
	}
	r, err := call("/local/run", map[string]string{"ticket": os.Args[1], "user": u.Username})
	if err != nil {
		if errors.Is(err, errRefused) {
			tell("انتهت صلاحية طلب الفتح. اضغط أيقونة البرنامج مرة أخرى.")
		} else {
			tell("خدمة Golden Remote متوقفة على الخادم. أبلغ مسؤول النظام.")
		}
		os.Exit(3)
	}
	in := bufio.NewReader(r.Body)
	var s start
	l, _ := in.ReadBytes('\n')
	if json.Unmarshal(l, &s) != nil || s.Path == "" {
		tell("رد غير مفهوم من الخادم. أبلغ مسؤول النظام.")
		os.Exit(3)
	}
	me := map[string]string{"user": u.Username, "id": s.ID, "app": s.App, "key": s.Key}
	c := command(s.Path, s.Args)
	if s.Folder == "documents" {
		d := filepath.Join(u.HomeDir, "Documents")
		if os.MkdirAll(d, 0o700) == nil {
			c.Dir = d
		}
	}
	if err := c.Start(); err != nil {
		me["error"] = err.Error()
		if x, e := call("/local/end", me); e == nil {
			x.Body.Close()
		}
		tell("تعذر تشغيل البرنامج على الخادم. أبلغ مسؤول النظام.")
		os.Exit(4)
	}
	go watch(in, r, me, c)
	c.Wait()
	if x, e := call("/local/end", me); e == nil {
		x.Body.Close()
	}
}

// watch listens for "close" from the admin, and reports back in if the server restarts. The program keeps running meanwhile.
func watch(in *bufio.Reader, r *http.Response, me map[string]string, c *exec.Cmd) {
	for {
		for {
			l, err := in.ReadBytes('\n')
			if err != nil {
				break
			}
			var m struct{ Close int }
			if json.Unmarshal(l, &m) == nil && m.Close == 1 {
				stop(c)
			}
		}
		r.Body.Close()
		for {
			time.Sleep(2 * time.Second)
			var err error
			if r, err = call("/local/run", me); err == nil {
				in = bufio.NewReader(r.Body)
				break
			}
		}
	}
}

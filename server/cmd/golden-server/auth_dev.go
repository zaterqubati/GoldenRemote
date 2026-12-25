//go:build !windows

package main

import (
	"crypto/subtle"
	"encoding/json"
	"os"
)

const authName = "development file"

// checkPassword reads test passwords from GR_TEST_USERS. This file is not part of the Windows build.
func checkPassword(user, password string) bool {
	b, err := os.ReadFile(os.Getenv("GR_TEST_USERS"))
	m := map[string]string{}
	if err != nil || json.Unmarshal(b, &m) != nil || password == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(m[user]), []byte(password)) == 1
}

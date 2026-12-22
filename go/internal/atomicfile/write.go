// write.go
// Copyright (c) 2026 Clove Twilight
// SPDX-License-Identifier: MIT

package atomicfile

import (
	"fmt"
	"os"
	"path/filepath"
)

func Write(path, text string) error {
	info, err := os.Lstat(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if info != nil && !info.Mode().IsRegular() {
		return fmt.Errorf("refusing to replace nonregular file %q", path)
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".jpcl-*.tmp")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.WriteString(text)
	if err == nil && info != nil {
		err = tmp.Chmod(info.Mode().Perm())
	}
	if err == nil {
		err = tmp.Sync()
	}
	closeErr := tmp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(tmp.Name(), path)
}

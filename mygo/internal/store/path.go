package store

import (
	"bytes"
	"database/sql"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"cadence/internal/domain"
	"github.com/google/uuid"
)

// DefaultDatabasePath resolves the cross-platform Cadence SQLite database path.
// On macOS it uses ~/Library/Application Support/Cadence/cadence.sqlite, matching the Swift app.
func DefaultDatabasePath() (string, error) {
	if env := strings.TrimSpace(os.Getenv("CADENCE_DB_PATH")); env != "" {
		return env, nil
	}
	base, err := appSupportRoot()
	if err != nil {
		return "", err
	}
	return ResolveDatabasePath(base)
}

func appSupportRoot() (string, error) {
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", domain.Err("无法获取用户主目录")
		}
		return filepath.Join(home, "Library", "Application Support"), nil
	}
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", domain.Err("无法获取应用配置目录")
	}
	return dir, nil
}

// ResolveDatabasePath resolves <root>/Cadence/cadence.sqlite and migrates legacy OrderBoard DB if needed.
func ResolveDatabasePath(root string) (string, error) {
	dir := filepath.Join(root, "Cadence")
	target := filepath.Join(dir, "cadence.sqlite")
	legacy := filepath.Join(root, "OrderBoard", "orderboard.sqlite")

	targetExists, err := pathExists(target)
	if err != nil {
		return "", err
	}
	if targetExists {
		return target, nil
	}
	legacyExists, err := pathExists(legacy)
	if err != nil {
		return "", err
	}
	if !legacyExists {
		return target, nil
	}

	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", domain.Err("无法创建 Cadence 数据目录")
	}
	if exists, err := pathExists(target); err != nil || exists {
		return target, err
	}
	if exists, err := pathExists(legacy + "-journal"); err != nil {
		return "", err
	} else if exists {
		return "", domain.Err("旧数据库正在更改或尚未完成恢复，请退出旧版后重试。")
	}

	staging := filepath.Join(dir, ".migrate-"+uuid.NewString())
	if err := os.Mkdir(staging, 0o755); err != nil {
		return "", domain.Err("无法创建临时迁移目录")
	}
	defer os.RemoveAll(staging)

	stagedDB := filepath.Join(staging, "cadence.sqlite")
	for _, suffix := range []string{"", "-wal", "-shm"} {
		src := legacy + suffix
		if ok, err := pathExists(src); err != nil {
			return "", err
		} else if ok {
			if err := copyFile(src, stagedDB+suffix); err != nil {
				return "", domain.Err("无法复制旧数据库文件")
			}
		}
	}
	// Verify the snapshot did not change while copying (matching Swift ApplicationSupportPath).
	for _, suffix := range []string{"", "-wal"} {
		src := legacy + suffix
		staged := stagedDB + suffix
		srcOK, err := pathExists(src)
		if err != nil {
			return "", err
		}
		stagedOK, err := pathExists(staged)
		if err != nil {
			return "", err
		}
		if srcOK || stagedOK {
			if !srcOK || !stagedOK || !filesEqual(src, staged) {
				return "", domain.Err("旧数据库正在更改或尚未完成恢复，请退出旧版后重试。")
			}
		}
	}
	if exists, err := pathExists(legacy + "-journal"); err != nil {
		return "", err
	} else if exists {
		return "", domain.Err("旧数据库正在更改或尚未完成恢复，请退出旧版后重试。")
	}
	if err := validateSQLiteFile(stagedDB); err != nil {
		return "", domain.Err("旧数据库副本校验失败，已停止迁移。")
	}
	for _, suffix := range []string{"-wal", "-shm", ""} {
		src := stagedDB + suffix
		dst := target + suffix
		if ok, _ := pathExists(src); ok {
			if err := os.Rename(src, dst); err != nil {
				return "", domain.Errf("无法迁移 %s", filepath.Base(dst))
			}
		} else if suffix != "" {
			if ok, _ := pathExists(dst); ok {
				_ = os.Remove(dst)
			}
		}
	}
	return target, nil
}

func filesEqual(a, b string) bool {
	ab, err := os.ReadFile(a)
	if err != nil {
		return false
	}
	bb, err := os.ReadFile(b)
	if err != nil {
		return false
	}
	return bytes.Equal(ab, bb)
}

func pathExists(p string) (bool, error) {
	_, err := os.Lstat(p)
	if err == nil {
		return true, nil
	}
	if os.IsNotExist(err) {
		return false, nil
	}
	return false, domain.Errf("无法访问 %s", p)
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	defer out.Close()
	if _, err := io.Copy(out, in); err != nil {
		return err
	}
	return out.Sync()
}

func validateSQLiteFile(path string) error {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return err
	}
	defer db.Close()
	var result string
	if err := db.QueryRow("PRAGMA quick_check").Scan(&result); err != nil {
		return err
	}
	if result != "ok" {
		return domain.Err("quick_check failed")
	}
	return nil
}

// Run in the generated SQLite driver with tests/kine_watch.sh.
package sqlite

import (
	"context"
	"database/sql"
	"fmt"
	"path/filepath"
	"reflect"
	"sync"
	"testing"

	"github.com/k3s-io/kine/pkg/drivers"
	"github.com/k3s-io/kine/pkg/drivers/generic"
	"github.com/k3s-io/kine/pkg/logstructured/sqllog"
	"github.com/k3s-io/kine/pkg/server"
)

func vk8sOpen(t testing.TB, path string) *generic.Generic {
	t.Helper()
	ctx, cancel := context.WithCancel(t.Context())
	var wg sync.WaitGroup
	t.Cleanup(func() { cancel(); wg.Wait() })
	_, d, err := NewVariant(ctx, &wg, "sqlite3", &drivers.Config{DataSourceName: path + "?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate"}, false)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func TestVK8SPointLookup(t *testing.T) {
	path := filepath.Join(t.TempDir(), "state.db")
	t.Run("older-store", func(t *testing.T) {
		d := vk8sOpen(t, path)
		// Recreate the upstream pair of binary indexes and preserve its rows.
		for _, q := range []string{
			"DROP INDEX vk8s_name_like",
			"CREATE INDEX kine_name_id_index ON kine (name,id)",
			`INSERT INTO kine(name,created,deleted,create_revision,prev_revision,lease,value)
    VALUES ('/registry/A',1,0,1,0,0,'old'),('/registry/a',1,0,2,0,0,'lower'),
    ('/registry/A',0,0,1,1,0,'new'),('/registry/b_c',1,0,4,0,0,'underscore'),
    ('/registry/A',0,1,1,3,0,''),('/registry/bxc',1,0,6,0,0,'different')`,
		} {
			if _, err := d.DB.Exec(q); err != nil {
				t.Fatal(err)
			}
		}
	})
	d := vk8sOpen(t, path)
	var indexes int
	if err := d.DB.QueryRow("SELECT count(*) FROM sqlite_master WHERE type='index' AND name IN ('kine_name_id_index','vk8s_name_like')").Scan(&indexes); err != nil || indexes != 2 || len(d.SQLitePointQueries) != 6 {
		t.Fatal(indexes, err)
	}
	queries := d.SQLitePointQueries
	for _, key := range []string{"/registry/A", "/registry/a", "/registry/b^_c", "/registry/%", "/registry/missing"} {
		for _, revision := range []int64{0, 2, 3, 5} {
			for _, start := range []string{"", "/registry/a"} {
				for _, keysOnly := range []bool{false, true} {
					for _, deleted := range []bool{false, true} {
						read := func(indexed bool) server.Events {
							d.SQLitePointQueries = nil
							if indexed {
								d.SQLitePointQueries = queries
							}
							var rows *sql.Rows
							var err error
							if revision == 0 {
								rows, err = d.ListCurrent(t.Context(), key, start, 0, deleted, keysOnly)
							} else {
								rows, err = d.List(t.Context(), key, start, 0, revision, deleted, keysOnly)
							}
							if err != nil {
								t.Fatal(err)
							}
							_, _, events, err := sqllog.RowsToEvents(rows, !keysOnly, false)
							if err != nil {
								t.Fatal(err)
							}
							return events
						}
						want, got := read(false), read(true)
						if !reflect.DeepEqual(got, want) {
							t.Fatalf("key %q rev %d start %q keysOnly %v deleted %v: got %v want %v", key, revision, start, keysOnly, deleted, got, want)
						}
						if key == "/registry/A" && revision == 3 && start == "" && len(got) != 2 {
							t.Fatal("case variants merged")
						}
					}
				}
			}
		}
	}
}

func BenchmarkVK8SPoint(b *testing.B) {
	d := vk8sOpen(b, filepath.Join(b.TempDir(), "state.db"))
	tx, err := d.DB.Begin()
	if err != nil {
		b.Fatal(err)
	}
	for i := 0; i < 2000; i++ {
		key := fmt.Sprintf("/registry/configmaps/test/item%04d", i)
		for j := 0; j < 4; j++ {
			if _, err := tx.Exec("INSERT INTO kine(name,created,deleted,create_revision,prev_revision,lease,value) VALUES (?,1,0,1,?,0,'object')", key, j); err != nil {
				b.Fatal(err)
			}
		}
	}
	if err := tx.Commit(); err != nil {
		b.Fatal(err)
	}
	queries := d.SQLitePointQueries
	for _, indexed := range []bool{false, true} {
		b.Run(fmt.Sprintf("indexed=%v", indexed), func(b *testing.B) {
			d.SQLitePointQueries = nil
			if indexed {
				d.SQLitePointQueries = queries
			}
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				rows, err := d.ListCurrent(b.Context(), "/registry/configmaps/test/item1234", "", 1, false, false)
				if err != nil {
					b.Fatal(err)
				}
				_, _, events, err := sqllog.RowsToEvents(rows, true, false)
				if err != nil || len(events) != 1 || events[0].KV.ModRevision != 4940 {
					b.Fatal(events, err)
				}
			}
		})
	}
}

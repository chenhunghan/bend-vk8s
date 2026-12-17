// Run in the generated SQLite driver with tests/kine_watch.sh.
package sqlite

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"sync"
	"testing"
	"time"

	"github.com/k3s-io/kine/pkg/drivers"
	"github.com/k3s-io/kine/pkg/drivers/generic"
	"github.com/k3s-io/kine/pkg/logstructured/sqllog"
	"github.com/k3s-io/kine/pkg/server"
)

func vk8sOpen(t testing.TB, path string) *generic.Generic {
	t.Helper()
	return vk8sOpenBatch(t, path, 500)
}

func vk8sOpenBatch(t testing.TB, path string, batch int64) *generic.Generic {
	t.Helper()
	ctx, cancel := context.WithCancel(t.Context())
	var wg sync.WaitGroup
	t.Cleanup(func() { cancel(); wg.Wait() })
	_, d, err := NewVariant(ctx, &wg, "sqlite3", &drivers.Config{PollBatchSize: batch, DataSourceName: path + "?_journal=WAL&cache=shared&_busy_timeout=30000&_txlock=immediate"}, false)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

// A checkpoint threshold must not cap a transaction or invalidate an older
// snapshot. SQLite can recycle the oversized log after the reader finishes.
func TestVK8SWALReuse(t *testing.T) {
	path := filepath.Join(t.TempDir(), "state.db")
	db := vk8sOpen(t, path).DB
	db.SetMaxOpenConns(3)
	ctx := t.Context()
	const limit = 640 << 10
	for i := 0; i < 2; i++ {
		conn, err := db.Conn(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		for name, want := range map[string]int{"wal_autocheckpoint": 128, "journal_size_limit": limit} {
			var got int
			if err := conn.QueryRowContext(ctx, "PRAGMA "+name).Scan(&got); err != nil || got != want {
				t.Fatalf("connection %d %s = %d, want %d, error %v", i, name, got, want, err)
			}
		}
	}
	if _, err := db.Exec("CREATE TABLE wal_probe (value BLOB)"); err != nil {
		t.Fatal(err)
	}
	// Use a private cache so SQLite's shared table locks do not serialize
	// the reader and writer before they reach the WAL.
	reader, err := sql.Open("sqlite3", "file:"+path+"?mode=ro&cache=private")
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	tx, err := reader.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	checkSnapshot := func() {
		t.Helper()
		var count int
		if err := tx.QueryRow("SELECT count(*) FROM wal_probe").Scan(&count); err != nil || count != 0 {
			t.Fatal(count, err)
		}
	}
	size := func() int64 {
		t.Helper()
		info, err := os.Stat(path + "-wal")
		if err != nil {
			t.Fatal(err)
		}
		return info.Size()
	}
	checkSnapshot()
	if _, err := db.Exec("INSERT INTO wal_probe VALUES(zeroblob(1048576))"); err != nil {
		t.Fatal(err)
	}
	checkSnapshot()
	if n := size(); n <= limit {
		t.Fatalf("expected a growing WAL with a pinned reader, got %d bytes", n)
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
	// The first commit can now finish the checkpoint. The next reuses it.
	for i := 0; i < 2; i++ {
		if _, err := db.Exec("INSERT INTO wal_probe VALUES(zeroblob(1))"); err != nil {
			t.Fatal(err)
		}
	}
	if n := size(); n > limit {
		t.Fatalf("recycled WAL retained %d bytes", n)
	}
	var total int
	if err := reader.QueryRow("SELECT sum(length(value)) FROM wal_probe").Scan(&total); err != nil || total != 1048578 {
		t.Fatal(total, err)
	}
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

// Exercise both quiet polls and single-key reads with the guest poll limit.
func BenchmarkVK8SReads(b *testing.B) {
	d := vk8sOpen(b, filepath.Join(b.TempDir(), "state.db"))
	if _, err := d.DB.Exec("INSERT INTO kine(name,created,deleted,create_revision,prev_revision,lease,value) VALUES ('/registry/test',1,0,1,0,0,'object')"); err != nil {
		b.Fatal(err)
	}
	for _, mode := range []string{"idle", "poll", "point", "update"} {
		b.Run(mode, func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				var rows *sql.Rows
				var err error
				switch mode {
				case "idle":
					rows, err = d.After(b.Context(), "%", 1, 500)
				case "poll":
					rows, err = d.After(b.Context(), "%", 0, 500)
				case "point":
					rows, err = d.ListCurrent(b.Context(), "/registry/test", "", 0, false, false)
				case "update":
					rows, err = d.ListCurrent(b.Context(), "/registry/test", "", 1, true, false)
				}
				if err != nil {
					b.Fatal(err)
				}
				_, _, events, err := sqllog.RowsToEvents(rows, true, mode == "idle" || mode == "poll")
				if err != nil || mode == "idle" && len(events) != 0 || mode != "idle" && len(events) != 1 {
					b.Fatal(events, err)
				}
			}
		})
	}
}

func TestVK8SPreparedReads(t *testing.T) {
	for _, batch := range []int64{0, 2, 500} {
		t.Run(fmt.Sprint(batch), func(t *testing.T) {
			d := vk8sOpenBatch(t, filepath.Join(t.TempDir(), "state.db"), batch)
			if len(d.SQLiteReads) != 3 || d.SQLiteReads[d.SQLitePoll] == nil || d.SQLitePollLimit != batch {
				t.Fatal("missing prepared read")
			}
			point := d.SQLitePointQueries[d.GetCurrentValSQL]
			if d.SQLiteReads[point] == nil || d.SQLiteReads[point+" LIMIT 1"] == nil {
				t.Fatal("missing prepared point lookup")
			}
			insert := func(key string) {
				t.Helper()
				if _, err := d.DB.Exec("INSERT INTO kine(name,created,deleted,create_revision,prev_revision,lease,value) VALUES (?,1,0,1,0,0,'object')", key); err != nil {
					t.Fatal(err)
				}
			}
			poll := func(prefix string, rev, limit int64) []int64 {
				t.Helper()
				rows, err := d.After(t.Context(), prefix, rev, limit)
				if err != nil {
					t.Fatal(err)
				}
				_, _, events, err := sqllog.RowsToEvents(rows, true, true)
				if err != nil {
					t.Fatal(err)
				}
				var ids []int64
				for _, e := range events {
					ids = append(ids, e.KV.ModRevision)
				}
				return ids
			}
			insert("/registry/a")
			if got := poll("%", 0, batch); !reflect.DeepEqual(got, []int64{1}) {
				t.Fatal(got)
			}
			insert("/registry/b")
			insert("/other/c")
			for _, prefix := range []string{"%", "/registry/%", "/other/c"} {
				for _, rev := range []int64{0, 1, 3} {
					for _, limit := range []int64{batch, 0, 1, 2, 500} {
						sql, reads := d.SQLitePoll, d.SQLiteReads
						d.SQLitePoll, d.SQLiteReads = "", nil
						want := poll(prefix, rev, limit)
						d.SQLitePoll, d.SQLiteReads = sql, reads
						if got := poll(prefix, rev, limit); !reflect.DeepEqual(want, got) {
							t.Fatalf("prefix %s revision %d limit %d: want %v got %v", prefix, rev, limit, want, got)
						}
					}
				}
			}
			ctx, cancel := context.WithCancel(t.Context())
			cancel()
			if rows, err := d.After(ctx, "%", 0, batch); err == nil {
				rows.Close()
				t.Fatal("canceled read succeeded")
			}
			if got := poll("%", 1, batch); !reflect.DeepEqual(got, []int64{2, 3}) {
				t.Fatal(got)
			}
			if len(d.SQLiteReads) != 3 {
				t.Fatal("retained a caller limit")
			}
		})
	}
}

// QueryRow holds a connection until Scan, even on a migration early return.
func TestVK8SMigrationConnections(t *testing.T) {
	d := vk8sOpen(t, filepath.Join(t.TempDir(), "state.db"))
	if n := d.DB.Stats().InUse; n != 0 {
		t.Fatalf("fresh store retained %d connections", n)
	}
	d.DB.SetMaxOpenConns(1)
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	for _, query := range []string{
		"CREATE TABLE key_value (id INTEGER PRIMARY KEY, name TEXT, value BLOB, ttl INTEGER)",
		"INSERT INTO key_value VALUES (1,'legacy','old',0),(2,'legacy','current',0)",
		"INSERT INTO key_value VALUES (3,'other','later',0)",
	} {
		if _, err := d.DB.ExecContext(ctx, query); err != nil {
			t.Fatal(err)
		}
		d.Migrate(ctx)
		if n := d.DB.Stats().InUse; n != 0 || ctx.Err() != nil {
			t.Fatalf("after %s retained %d connections, context error %v", query, n, ctx.Err())
		}
	}
	var count int
	var value string
	if err := d.DB.QueryRowContext(ctx, "SELECT COUNT(*), MAX(value) FROM kine").Scan(&count, &value); err != nil || count != 1 || value != "current" {
		t.Fatal(count, value, err)
	}
}

func TestVK8SCompactIndexes(t *testing.T) {
	for _, old := range []bool{false, true} {
		t.Run(fmt.Sprintf("legacy=%t", old), func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "state.db")
			d := vk8sOpen(t, path)
			exec := func(q string) {
				t.Helper()
				if _, err := d.DB.Exec(q); err != nil {
					t.Fatal(err)
				}
			}
			exec("INSERT INTO kine(name,prev_revision,deleted) VALUES ('compact_rev_key',2,0),('a',0,0),('a',2,0),('b',0,0),('b',4,1),('a',3,0),('c',0,0)")
			indexes := func() []string {
				t.Helper()
				rows, err := d.DB.Query("SELECT sql FROM sqlite_master WHERE type='index' AND tbl_name='kine' ORDER BY name")
				if err != nil {
					t.Fatal(err)
				}
				defer rows.Close()
				var definitions []string
				for rows.Next() {
					var definition string
					if err := rows.Scan(&definition); err != nil {
						t.Fatal(err)
					}
					definitions = append(definitions, definition)
				}
				if err := rows.Err(); err != nil {
					t.Fatal(err)
				}
				return definitions
			}
			if old {
				exec("DROP INDEX kine_id_deleted_index")
				exec("DROP INDEX kine_id_compact_rev_key_with_prev_revision_index")
				exec("CREATE INDEX kine_id_deleted_index ON kine(id,deleted)")
				exec("CREATE INDEX kine_id_compact_rev_key_with_prev_revision_index ON kine(id,name,prev_revision) WHERE name != 'compact_rev_key' AND prev_revision != 0")
				exec("CREATE INDEX kine_name_index ON kine(name)")
				exec("CREATE INDEX kine_prev_revision_index ON kine(prev_revision)")
			}
			before := indexes()
			if !old && len(before) != 4 {
				t.Fatal(before)
			}
			if err := d.DB.Close(); err != nil {
				t.Fatal(err)
			}
			d = vk8sOpen(t, path)
			if after := indexes(); !reflect.DeepEqual(before, after) {
				t.Fatalf("indexes changed on reopen %v -> %v", before, after)
			}
			if _, err := d.DB.Exec("INSERT INTO kine(name,prev_revision) VALUES ('a',3)"); err == nil {
				t.Fatal("duplicate revision accepted")
			}
			for _, step := range []struct {
				revision, removed int64
				ids               string
			}{{5, 3, "1,3,6,7"}, {7, 1, "1,6,7"}} {
				if got, err := d.Compact(t.Context(), step.revision); err != nil || got != step.removed {
					t.Fatal(got, err)
				}
				var ids string
				if err := d.DB.QueryRow("SELECT group_concat(id) FROM (SELECT id FROM kine ORDER BY id)").Scan(&ids); err != nil || ids != step.ids {
					t.Fatal(ids, err)
				}
			}
		})
	}
}

// Use -benchtime=2000x for four revisions of each of 500 keys. Disable
// automatic checkpoints only here so the WAL records every frame written.
func BenchmarkVK8SRevisionWrites(b *testing.B) {
	path := filepath.Join(b.TempDir(), "state.db")
	d := vk8sOpen(b, path)
	conn, err := d.DB.Conn(b.Context())
	if err != nil {
		b.Fatal(err)
	}
	defer conn.Close()
	for _, q := range []string{"PRAGMA wal_autocheckpoint=0", "PRAGMA wal_checkpoint(TRUNCATE)"} {
		if _, err := conn.ExecContext(b.Context(), q); err != nil {
			b.Fatal(err)
		}
	}
	data := make([]byte, 700)
	b.ResetTimer()
	for i := 1; i <= b.N; i++ {
		first := (i-1)%500 + 1
		key := fmt.Sprintf("/registry/configmaps/default/fixture-%03d", first)
		_, err := conn.ExecContext(b.Context(),
			"INSERT INTO kine(name,created,deleted,create_revision,prev_revision,lease,value,old_value) VALUES(?,?,?,?,?,0,?,?)",
			key, i <= 500, i > 1500 && i%5 == 0, first, max(0, i-500), data, data)
		if err != nil {
			b.Fatal(err)
		}
	}
	b.StopTimer()
	wal, err := os.Stat(path + "-wal")
	if err != nil {
		b.Fatal(err)
	}
	b.ReportMetric(float64(wal.Size())/float64(b.N), "WAL-B/op")
	if _, err := conn.ExecContext(b.Context(), "PRAGMA wal_checkpoint(TRUNCATE)"); err != nil {
		b.Fatal(err)
	}
	db, err := os.Stat(path)
	if err != nil {
		b.Fatal(err)
	}
	b.ReportMetric(float64(db.Size())/float64(b.N), "DB-B/op")
}

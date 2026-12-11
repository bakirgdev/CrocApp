// Package relaycache resolves croc's public relay pool and holds the relay
// picked for generated codes, in memory for the process (the v11 CLI keeps it
// in a file), plus ForCode, the pool lookup that maps a code to its relay. It
// is internal so croctest can use and seed it without adding to the gobind API.
package relaycache

import (
	"context"
	"os"
	"path/filepath"
	"slices"
	"sync"

	"github.com/schollz/croc/v11/src/codephrase"
	"github.com/schollz/croc/v11/src/comm"
	"github.com/schollz/croc/v11/src/publicrelay"
)

// Resolve returns croc's public relay pool as the v11 CLI resolves it: the
// TXT record at relays.getcroc.com, or croc's frozen four on a lookup failure,
// with every address seen before kept as a receive candidate. The lookup reads
// croc's proxy globals, so call it with them set. A var so tests can stand in
// a fixed pool.
var Resolve = func(ctx context.Context) (publicrelay.Directory, error) {
	return publicrelay.Resolver{LookupTXT: comm.LookupTXT, CacheFile: cacheFile()}.Resolve(ctx)
}

// cacheFile is where the last directory is kept, so addresses a lookup no
// longer lists stay receive candidates. On iOS and in the macOS sandbox the
// cache directory is in the app's container. "" (no cache dir) disables it.
func cacheFile() string {
	dir, err := os.UserCacheDir()
	if err != nil {
		return ""
	}
	return filepath.Join(dir, "croc", "relay-directory.json")
}

// ForCode returns the relay in pool that code maps to, the one both peers
// use when neither sets a custom relay.
func ForCode(code string, pool []string) (string, error) {
	index, err := codephrase.RelayIndex(code, len(pool))
	if err != nil {
		return "", err
	}
	return pool[index], nil
}

// The cache holds an address, not an index, because the pool can change
// between transfers.
var best struct {
	sync.Mutex
	address string
}

// Get returns the cached relay's index in pool, or calls pick and caches its
// result. A cached relay no longer in pool, or a failed pick, is not used.
func Get(pool []string, pick func() (int, error)) (int, error) {
	best.Lock()
	defer best.Unlock()
	if index := slices.Index(pool, best.address); best.address != "" && index >= 0 {
		return index, nil
	}
	index, err := pick()
	if err != nil {
		return 0, err
	}
	best.address = pool[index]
	return index, nil
}

// Set caches address as if pick had returned it.
func Set(address string) {
	best.Lock()
	best.address = address
	best.Unlock()
}

// Forget clears the cache, so the next Get picks again.
func Forget() { Set("") }

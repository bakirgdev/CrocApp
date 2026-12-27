package crocmobile

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"github.com/bakirgdev/CrocApp/crocmobile/internal/relaycache"
	"github.com/schollz/croc/v11/src/publicrelay"
)

// wantPool is the pool croc's directory (TXT relays.getcroc.com) listed on
// 2026-12-27. Tests resolve to it, so none depends on DNS.
var wantPool = []string{
	"1.getcroc.com:9009",
	"2.getcroc.com:9009",
	"3.getcroc.com:9009",
	"4.getcroc.com:9009",
	"croc.fyrastack.com:9009",
	"relay.crocapp.dev:9009",
	"croc1.neveda.com.br:9009",
	"croc.hashpwn.net:9009",
	"croc2.hashpwn.net:9009",
}

func init() {
	relaycache.Resolve = func(context.Context) (publicrelay.Directory, error) {
		return publicrelay.Directory{Addresses: wantPool}, nil
	}
}

// oracleIndex computes the pool index without croc's code: SHA-256 as a
// big-endian integer mod the pool size.
func oracleIndex(code string) int { return oracleIndexOf(code, len(wantPool)) }

func oracleIndexOf(code string, size int) int {
	sum := sha256.Sum256([]byte(code))
	return int(new(big.Int).Mod(new(big.Int).SetBytes(sum[:]), big.NewInt(int64(size))).Int64())
}

// The fallback pool and its order are protocol: older peers hash over it, so
// a croc bump that changes it must fail here.
func TestFallbackPool(t *testing.T) {
	if got := publicrelay.FallbackRelays(); !slices.Equal(got, wantPool[:4]) {
		t.Errorf("FallbackRelays() = %v, want %v", got, wantPool[:4])
	}
}

// customCodes returns one custom code per pool index.
func customCodes(t *testing.T) []string {
	t.Helper()
	codes := make([]string, len(wantPool))
	found := 0
	for i := 0; found < len(codes) && i < 1000; i++ {
		code := fmt.Sprintf("custom-code-%d", i)
		if idx := oracleIndex(code); codes[idx] == "" {
			codes[idx] = code
			found++
		}
	}
	if found < len(codes) {
		t.Fatalf("found codes for %d of %d indices", found, len(codes))
	}
	return codes
}

func TestRelayForCode(t *testing.T) {
	for idx, code := range customCodes(t) {
		if got, err := relaycache.ForCode(code, wantPool); err != nil || got != wantPool[idx] {
			t.Errorf("relaycache.ForCode(%q) = %q, %v, want %q", code, got, err, wantPool[idx])
		}
	}
}

func TestBuildCrocOptionsPublicPool(t *testing.T) {
	defaults := []*Options{
		{},
		{RelayAddress: DefaultRelayAddress(), RelayAddress6: DefaultRelayAddress6()},
		{RelayAddress: " " + DefaultRelayAddress() + " ", RelayAddress6: "  "},
	}
	for idx, code := range customCodes(t) {
		for _, o := range defaults {
			for _, sender := range []bool{true, false} {
				c := mustBuildCrocOptions(t, sender, code, o)
				if c.RelayAddress != wantPool[idx] || c.RelayAddress6 != "" || !c.PublicRelay {
					t.Errorf("code %q, options %+v, sender=%v: relay (%q, %q, public=%v), want (%q, \"\", public=true)",
						code, *o, sender, c.RelayAddress, c.RelayAddress6, c.PublicRelay, wantPool[idx])
				}
				if c.RelayPassword != "pass123" {
					t.Errorf("blank password = %q, want croc's default", c.RelayPassword)
				}
			}
		}
	}
}

// A receive on the public pool also tries the relays a code mapped to in
// older pools, newest first, so a sender on croc 11.6.9 (five relays, CrocApp
// 1.4.1) or 11.6.8 (four) still meets it. A sender needs none.
func TestBuildCrocOptionsReceiveCandidates(t *testing.T) {
	for idx, code := range customCodes(t) {
		recv := mustBuildCrocOptions(t, false, code, &Options{})
		if len(recv.RelayCandidates) == 0 || recv.RelayCandidates[0] != wantPool[idx] {
			t.Fatalf("code %q: candidates %v, want %q first", code, recv.RelayCandidates, wantPool[idx])
		}
		for _, size := range []int{5, 4} {
			if old := wantPool[oracleIndexOf(code, size)]; !slices.Contains(recv.RelayCandidates, old) {
				t.Errorf("code %q: candidates %v lack %q, its relay in a %d-relay pool", code, recv.RelayCandidates, old, size)
			}
		}
		if send := mustBuildCrocOptions(t, true, code, &Options{}); send.RelayCandidates != nil {
			t.Errorf("code %q: sender candidates %v, want none", code, send.RelayCandidates)
		}
	}
	if c := mustBuildCrocOptions(t, false, "custom-code-0", &Options{RelayAddress: "relay.example:9009"}); c.RelayCandidates != nil {
		t.Errorf("custom relay: candidates %v, want none", c.RelayCandidates)
	}
}

func TestBuildCrocOptionsPoolOff(t *testing.T) {
	tests := []struct {
		name   string
		o      Options
		v4, v6 string
	}{
		{"local only", Options{OnlyLocal: true}, "croc.schollz.com:9009", "croc6.schollz.com:9009"},
		{"custom v4", Options{RelayAddress: " relay.example:9009 "}, "relay.example:9009", ""},
		{"custom v4, default v6", Options{RelayAddress: "relay.example:9009", RelayAddress6: DefaultRelayAddress6()}, "relay.example:9009", ""},
		{"custom v6", Options{RelayAddress6: "[::1]:9009"}, "", "[::1]:9009"},
		{"custom v6, default v4", Options{RelayAddress: DefaultRelayAddress(), RelayAddress6: "[::1]:9009"}, "", "[::1]:9009"},
		{"custom pair", Options{RelayAddress: "relay.example:9009", RelayAddress6: "[::1]:9009"}, "relay.example:9009", "[::1]:9009"},
		{"custom pair, local only", Options{RelayAddress: "relay.example:9009", RelayAddress6: "[::1]:9009", OnlyLocal: true}, "relay.example:9009", "[::1]:9009"},
		{"sender IP", Options{PeerIP: "10.0.0.1:9009"}, "croc.schollz.com:9009", "croc6.schollz.com:9009"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if usesPublicRelay(&tt.o) {
				t.Error("usesPublicRelay = true, want false")
			}
			for _, code := range customCodes(t) {
				c := mustBuildCrocOptions(t, false, code, &tt.o)
				if c.RelayAddress != tt.v4 || c.RelayAddress6 != tt.v6 || c.PublicRelay {
					t.Errorf("code %q: relay (%q, %q, public=%v), want (%q, %q, public=false)",
						code, c.RelayAddress, c.RelayAddress6, c.PublicRelay, tt.v4, tt.v6)
				}
			}
		})
	}
}

// probeOnly answers only for the relay at index and counts every call.
func probeOnly(index int, calls *atomic.Int32) func(context.Context, string, time.Duration) (time.Duration, error) {
	return func(_ context.Context, address string, _ time.Duration) (time.Duration, error) {
		calls.Add(1)
		if address == wantPool[index] {
			return time.Millisecond, nil
		}
		return 0, errors.New("unreachable")
	}
}

func TestGeneratePublicCodeMapsToProbedRelay(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	for idx := range wantPool {
		forgetPublicRelay()
		var calls atomic.Int32
		code, err := generatePublicCode(context.Background(), probeOnly(idx, &calls), false, wantPool)
		if err != nil {
			t.Fatalf("index %d: %v", idx, err)
		}
		if got := oracleIndex(code); got != idx {
			t.Errorf("generated %q maps to index %d, want %d", code, got, idx)
		}
		c := mustBuildCrocOptions(t, true, code, &Options{})
		if c.RelayAddress != wantPool[idx] || c.RelayAddress6 != "" || !c.PublicRelay {
			t.Errorf("generated %q: relay (%q, %q, public=%v), want %q", code, c.RelayAddress, c.RelayAddress6, c.PublicRelay, wantPool[idx])
		}
	}
}

func TestSelectPublicRelayCachesUntilForgotten(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	forgetPublicRelay()
	var first, cached, after atomic.Int32
	if idx, err := selectPublicRelay(context.Background(), probeOnly(2, &first), wantPool); err != nil || idx != 2 {
		t.Fatalf("first select = %d, %v; want 2", idx, err)
	}
	if idx, err := selectPublicRelay(context.Background(), probeOnly(3, &cached), wantPool); err != nil || idx != 2 {
		t.Fatalf("cached select = %d, %v; want 2", idx, err)
	}
	if n := cached.Load(); n != 0 {
		t.Errorf("cached select probed %d relays, want 0", n)
	}
	forgetPublicRelay()
	if idx, err := selectPublicRelay(context.Background(), probeOnly(3, &after), wantPool); err != nil || idx != 3 {
		t.Errorf("select after forget = %d, %v; want 3", idx, err)
	}
}

// The cache keeps an address: a pool that grows keeps the pick, one that
// drops the cached relay picks again.
func TestSelectPublicRelayFollowsThePool(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	forgetPublicRelay()
	var first, grown, shrunk atomic.Int32
	if idx, err := selectPublicRelay(context.Background(), probeOnly(4, &first), wantPool[:5]); err != nil || idx != 4 {
		t.Fatalf("first select = %d, %v; want 4", idx, err)
	}
	if idx, err := selectPublicRelay(context.Background(), probeOnly(1, &grown), wantPool); err != nil || idx != 4 || grown.Load() != 0 {
		t.Errorf("select in the grown pool = %d, %v after %d probes; want 4 from the cache", idx, err, grown.Load())
	}
	if idx, err := selectPublicRelay(context.Background(), probeOnly(1, &shrunk), wantPool[:4]); err != nil || idx != 1 {
		t.Errorf("select without the cached relay = %d, %v; want 1", idx, err)
	}
}

func TestSelectPublicRelayFailureIsNotCached(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	forgetPublicRelay()
	down := func(context.Context, string, time.Duration) (time.Duration, error) {
		return 0, errors.New("unreachable")
	}
	if _, err := generatePublicCode(context.Background(), down, false, wantPool); err == nil {
		t.Fatal("generatePublicCode with every relay down: want error")
	}
	var calls atomic.Int32
	if idx, err := selectPublicRelay(context.Background(), probeOnly(1, &calls), wantPool); err != nil || idx != 1 {
		t.Errorf("select after failure = %d, %v; want 1", idx, err)
	}
}

// CancelStart reaches a generated-code send still probing the pool. The probe
// here never answers, so only the cancel can end it: the start fails as
// cancelled, shows no code, and leaves the engine free.
func TestCancelStartStopsTheRelayProbe(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	forgetPublicRelay()
	defer func(p publicrelay.Probe) { relayProbe = p }(relayProbe)
	probing := make(chan struct{}, len(wantPool))
	relayProbe = func(ctx context.Context, _ string, _ time.Duration) (time.Duration, error) {
		probing <- struct{}{}
		<-ctx.Done()
		return 0, ctx.Err()
	}
	file := filepath.Join(t.TempDir(), "f.txt")
	if err := os.WriteFile(file, []byte("hi"), 0o644); err != nil {
		t.Fatal(err)
	}
	o := NewOptionsDefault()
	o.WorkDir = t.TempDir()
	d := newLifecycleRecorder()
	errc := make(chan error, 1)
	go func() {
		_, err := StartSend(file, "", o, d)
		errc <- err
	}()

	<-probing
	CancelStart()
	select {
	case err := <-errc:
		if code := startCode(t, err); code != codeCancelled {
			t.Errorf("start cancelled during the probe: code %s, want %s", code, codeCancelled)
		}
	case <-time.After(publicrelay.ProbeTimeout / 2):
		t.Fatal("StartSend still running half a probe timeout after CancelStart")
	}
	d.mu.Lock()
	shown := d.codeReady
	d.mu.Unlock()
	if shown != 0 {
		t.Errorf("OnCodeReady called %d times for a cancelled start", shown)
	}
	if err := lockTransfer(); err != nil {
		t.Fatalf("after the cancelled start: %v", err)
	}
	activeMu.Unlock()
	CancelStart() // nothing pending: a no-op
}

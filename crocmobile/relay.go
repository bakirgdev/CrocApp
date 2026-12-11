package crocmobile

import (
	"context"
	"strings"

	"github.com/bakirgdev/CrocApp/crocmobile/internal/relaycache"
	"github.com/schollz/croc/v11/src/codephrase"
	"github.com/schollz/croc/v11/src/croc"
	"github.com/schollz/croc/v11/src/models"
	"github.com/schollz/croc/v11/src/publicrelay"
	"github.com/schollz/croc/v11/src/tcp"
)

// croc's package init logs at debug level to stdout until NewCtx applies
// Options.Debug, and the relay directory lookup (relaycache.Resolve) runs
// before NewCtx: without this, a process's first start prints croc's debug
// lines to stdout.
func init() { croc.Debug(false) }

// relayProbe pings one relay for generatePublicCode. A var so tests can stand
// in a probe that never answers.
var relayProbe publicrelay.Probe = tcp.MeasureServerLatencyContext

// DefaultRelayAddress is croc's default IPv4 relay. A relay setting that is
// blank or equal to it is not custom, so the public relay pool applies.
func DefaultRelayAddress() string { return models.DEFAULT_RELAY }

// DefaultRelayAddress6 is croc's default IPv6 relay; see DefaultRelayAddress.
func DefaultRelayAddress6() string { return models.DEFAULT_RELAY6 }

type relayRoute struct {
	v4, v6 string
	public bool
}

// resolveRelay is the v11 CLI's relay choice (cli.go usesPublicRelay,
// assignPublicRelayForCode), shared by send and receive. A peer on a stock CLI
// derives its relay from the code and the same pool, so any divergence here
// makes most codes miss the other side's room. pool is used only when
// usesPublicRelay(o) (relaycache.Resolve).
func resolveRelay(code string, o *Options, pool publicrelay.Directory) (relayRoute, error) {
	// A custom relay is passed as set, the other side blanked. Unlike the CLI,
	// which always blanks v6 when v4 is custom, a custom pair keeps both
	// (deliberate: the CLI silently discards a custom v6 relay).
	if v4, v6 := customRelays(o); v4 != "" || v6 != "" {
		return relayRoute{v4: v4, v6: v6}, nil
	}
	if !usesPublicRelay(o) {
		return relayRoute{v4: models.DEFAULT_RELAY, v6: models.DEFAULT_RELAY6}, nil
	}
	relay, err := relaycache.ForCode(code, pool.Addresses)
	if err != nil {
		return relayRoute{}, err
	}
	return relayRoute{v4: relay, public: true}, nil
}

func usesPublicRelay(o *Options) bool {
	v4, v6 := customRelays(o)
	return v4 == "" && v6 == "" && !o.OnlyLocal && strings.TrimSpace(o.PeerIP) == ""
}

// customRelays returns each relay address set to something other than croc's
// default, or "" for that side.
func customRelays(o *Options) (v4, v6 string) {
	v4 = strings.TrimSpace(o.RelayAddress)
	if v4 == models.DEFAULT_RELAY {
		v4 = ""
	}
	v6 = strings.TrimSpace(o.RelayAddress6)
	if v6 == models.DEFAULT_RELAY6 {
		v6 = ""
	}
	return v4, v6
}

// generatePublicCode is the CLI's generated-code path for the public pool: the
// first relay to answer a ping wins, and the code is drawn so that it maps to
// that relay. With none answering, the send fails as the CLI's does. A
// cancelled ctx ends the probe at once and returns the context's error.
// letters draws a letter code (croc --letters) instead of words.
func generatePublicCode(ctx context.Context, probe publicrelay.Probe, letters bool, pool []string) (string, error) {
	index, err := selectPublicRelay(ctx, probe, pool)
	if err != nil {
		if ctxErr := ctx.Err(); ctxErr != nil {
			return "", ctxErr
		}
		return "", &codedError{code: codeNoPublicRelay, err: err}
	}
	if letters {
		return codephrase.GenerateLettersForRelay(index, len(pool))
	}
	return codephrase.GenerateForRelay(index, len(pool))
}

// selectPublicRelay is the CLI's best-relay cache (cli.go selectPublicRelay).
func selectPublicRelay(ctx context.Context, probe publicrelay.Probe, pool []string) (int, error) {
	return relaycache.Get(pool, func() (int, error) {
		index, _, err := publicrelay.SelectFirst(ctx, pool, publicrelay.ProbeTimeout, probe)
		return index, err
	})
}

// forgetPublicRelay mirrors the CLI clearing its cache when a send on a
// generated public code cannot reach the relay.
func forgetPublicRelay() { relaycache.Forget() }

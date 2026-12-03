package crocmobile

import (
	"context"
	"errors"
	"io"
	"testing"
	"time"

	"github.com/schollz/croc/v11/src/croc"
)

// verifyRecorder hands each OnVerify payload to the test.
type verifyRecorder struct {
	errorDelegate
	shown chan string
	panic bool
}

func (r *verifyRecorder) OnVerify(j string) {
	if r.panic {
		panic("delegate")
	}
	r.shown <- j
}

func challenge(a, b string) croc.SASChallenge { return croc.SASChallenge{Words: [2]string{a, b}} }

type verifyResult struct {
	match bool
	err   error
}

func startVerify(ctx context.Context, s *session, c croc.SASChallenge) chan verifyResult {
	out := make(chan verifyResult, 1)
	go func() {
		m, err := s.verifySAS(ctx, c)
		out <- verifyResult{m, err}
	}()
	return out
}

func awaitResult(t *testing.T, out chan verifyResult) verifyResult {
	t.Helper()
	select {
	case r := <-out:
		return r
	case <-time.After(5 * time.Second):
		t.Fatal("verifySAS did not return")
		return verifyResult{}
	}
}

func TestVerifySASAnswersEachChallenge(t *testing.T) {
	rec := &verifyRecorder{shown: make(chan string, 2)}
	s := &session{delegate: rec}
	s.verify(true) // nothing pending: dropped, must not answer the next challenge

	out := startVerify(context.Background(), s, challenge("aimless", "istanbul"))
	if got, want := <-rec.shown, `{"words":["aimless","istanbul"]}`; got != want {
		t.Fatalf("OnVerify payload %s, want %s", got, want)
	}
	s.verify(false)
	if r := awaitResult(t, out); r.match || r.err != nil {
		t.Fatalf("first challenge = %+v, want no match, nil error", r)
	}
	s.verify(true) // answered already: dropped

	// A reconnect asks again with new words and needs a new answer.
	out = startVerify(context.Background(), s, challenge("tracker", "therapist"))
	<-rec.shown
	s.verify(true)
	if r := awaitResult(t, out); !r.match || r.err != nil {
		t.Fatalf("second challenge = %+v, want match, nil error", r)
	}
}

func TestVerifySASEndsWithContext(t *testing.T) {
	rec := &verifyRecorder{shown: make(chan string, 1)}
	s := &session{delegate: rec}
	ctx, cancel := context.WithCancel(context.Background())
	out := startVerify(ctx, s, challenge("a", "b"))
	<-rec.shown
	cancel()
	if r := awaitResult(t, out); r.match || !errors.Is(r.err, context.Canceled) {
		t.Fatalf("cancelled challenge = %+v, want no match, context.Canceled", r)
	}
	s.verify(true) // the cancelled challenge is gone: dropped, no panic, no block
}

func TestVerifySASRefusesWhenTheDelegatePanics(t *testing.T) {
	s := &session{delegate: &verifyRecorder{panic: true}}
	if r := awaitResult(t, startVerify(context.Background(), s, challenge("a", "b"))); r.match || r.err == nil {
		t.Fatalf("panicking delegate = %+v, want no match and an error", r)
	}
	if !s.verifyBroken.Load() {
		t.Fatal("verifyBroken unset: croc's refusal would read as the user's no")
	}
}

func TestSessionAlwaysSetsAVerifier(t *testing.T) {
	co := mustBuildCrocOptions(t, true, "secret-code", &Options{})
	c, err := croc.New(co)
	if err != nil {
		t.Fatal(err)
	}
	if newSession(c, func() {}, &errorDelegate{}, true).client.Options.VerifySAS == nil {
		t.Fatal("VerifySAS unset: a peer's --confirm would refuse the transfer")
	}
}

func TestUnsecuredDrop(t *testing.T) {
	drop := errors.New("transfer disconnected: EOF")
	cases := []struct {
		name               string
		err                error
		secured, wordsSeen bool
		want               string
	}{
		{"drop before the handshake ends", drop, false, false, codeWrongCode},
		{"drop after the channel is secured", drop, true, false, codeConnectionLost},
		{"drop while comparing words", drop, false, true, codeVerifyDeclined},
		{"drop after comparing and securing", drop, true, true, codeConnectionLost},
		{"sender's bare EOF while comparing words", io.EOF, false, true, codeVerifyDeclined},
		{"bare EOF without words", io.EOF, false, false, codeOther},
		{"other error", errors.New("bad password"), false, false, codeBadPassword},
		{"failed reconnect after comparing words", errors.New("transfer disconnected: EOF (reconnect attempt 1 failed: could not reconnect to any relay)"), false, true, codeConnectionLost},
		{"reconnects used up", errors.New("transfer disconnected after 3 reconnect attempts: EOF"), false, false, codeConnectionLost},
	}
	for _, c := range cases {
		if got := classify(unsecuredDrop(c.err, c.secured, c.wordsSeen)); got != c.want {
			t.Errorf("%s: %s, want %s", c.name, got, c.want)
		}
	}
	if unsecuredDrop(nil, false, false) != nil {
		t.Error("nil error must stay nil")
	}
}

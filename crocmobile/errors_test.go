package crocmobile

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"io"
	"log"
	"net"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/schollz/croc/v11/src/croc"
	"github.com/schollz/croc/v11/src/tcp"
)

const testRelayPassword = "pass123"

// startTestRelay runs a real croc relay (control port plus two data ports) on
// localhost for the length of the test.
func startTestRelay(t *testing.T) string {
	t.Helper()
	ports := make([]string, 3)
	for i := range ports {
		l, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		ports[i] = strconv.Itoa(l.Addr().(*net.TCPAddr).Port)
		l.Close()
	}
	ctx, cancel := context.WithCancel(context.Background())
	var wg sync.WaitGroup
	t.Cleanup(func() {
		cancel()
		wg.Wait()
	})
	for i, port := range ports {
		banner := []string{}
		if i == 0 {
			banner = append(banner, strings.Join(ports[1:], ","))
		}
		wg.Go(func() { _ = tcp.RunCtx(ctx, "warn", "127.0.0.1", port, testRelayPassword, banner...) })
	}
	deadline := time.Now().Add(5 * time.Second)
	for _, port := range ports {
		for {
			conn, err := net.DialTimeout("tcp", net.JoinHostPort("127.0.0.1", port), 50*time.Millisecond)
			if err == nil {
				conn.Close()
				break
			}
			if time.Now().After(deadline) {
				t.Fatalf("test relay port %s: %v", port, err)
			}
			time.Sleep(10 * time.Millisecond)
		}
	}
	return net.JoinHostPort("127.0.0.1", ports[0])
}

func testClientOptions(sender bool, relay, password, secret string) croc.Options {
	return croc.Options{
		IsSender: sender, SharedSecret: secret, RelayAddress: relay, RelayPassword: password,
		Curve: "p256", HashAlgorithm: "xxhash", DisableLocal: true, NoPrompt: true,
		IgnoreStdin: true, DisableClipboard: true, NoMultiplexing: true,
	}
}

// runClient runs one real croc client to completion and returns its error.
func runClient(t *testing.T, ctx context.Context, o croc.Options) error {
	t.Helper()
	err, _ := runClientState(t, ctx, o)
	return err
}

// runClientState also reports whether the client secured its channel, which
// session.run hands to unsecuredDrop.
func runClientState(t *testing.T, ctx context.Context, o croc.Options) (err error, secured bool) {
	t.Helper()
	c, err := croc.NewCtx(ctx, o)
	if err != nil {
		t.Fatalf("croc.NewCtx: %v", err)
	}
	defer func() { secured = c.Step1ChannelSecured }()
	if !o.IsSender {
		return c.Receive(), false
	}
	f := filepath.Join(t.TempDir(), "f.txt")
	if err := os.WriteFile(f, []byte("hi"), 0o644); err != nil {
		t.Fatal(err)
	}
	files, empty, folders, err := croc.GetFilesInfo([]string{f}, false, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	return c.Send(files, empty, folders), false
}

func timeout(t *testing.T, d time.Duration) context.Context {
	ctx, cancel := context.WithTimeout(context.Background(), d)
	t.Cleanup(cancel)
	return ctx
}

func wantCode(t *testing.T, name string, err error, want string) {
	t.Helper()
	if err == nil {
		t.Fatalf("%s: no error, want code %s", name, want)
	}
	if got := classify(err); got != want {
		t.Errorf("%s: classify(%q) = %s, want %s", name, err, got, want)
	}
}

// Errors produced by real croc clients against a real local relay, so a croc
// bump that changes their text or wrapping fails here.
func TestClassifyLiveCrocErrors(t *testing.T) {
	relay := startTestRelay(t)

	t.Run("bad relay password", func(t *testing.T) {
		err := runClient(t, timeout(t, 10*time.Second), testClientOptions(false, relay, "wrong", "alpha-bravo-charlie"))
		wantCode(t, "receive", err, codeBadPassword)
	})

	t.Run("relay unreachable", func(t *testing.T) {
		recv := runClient(t, timeout(t, 10*time.Second), testClientOptions(false, "127.0.0.1:1", testRelayPassword, "alpha-bravo-charlie"))
		wantCode(t, "receive", recv, codeRelayUnreachable)
		send := runClient(t, timeout(t, 20*time.Second), testClientOptions(true, "127.0.0.1:1", testRelayPassword, "alpha-bravo-charlie"))
		wantCode(t, "send", send, codeRelayUnreachable)
		if !errors.Is(send, croc.ErrRelayConnection) {
			t.Errorf("send error %q no longer wraps croc.ErrRelayConnection", send)
		}
	})

	t.Run("wrong code in the same room", func(t *testing.T) {
		ctx := timeout(t, 20*time.Second)
		sendErr := make(chan error, 1)
		go func() {
			sendErr <- runClient(t, ctx, testClientOptions(true, relay, testRelayPassword, "kilo-bravo-charlie"))
		}()
		time.Sleep(500 * time.Millisecond)
		// croc 11.6.8 and later report this receive as "transfer disconnected"; session.run
		// maps it back through unsecuredDrop.
		recv, secured := runClientState(t, ctx, testClientOptions(false, relay, testRelayPassword, "kilo-delta-echo"))
		wantCode(t, "receive", unsecuredDrop(recv, secured, false), codeWrongCode)
		wantCode(t, "send", <-sendErr, codeWrongCode)
	})

	// With LAN on, a receiver meeting the sender through the relay sends an
	// address request encrypted with its code; a sender with another code
	// closes the connection, which the receiver reads as EOF.
	t.Run("wrong code in the same room, LAN on", func(t *testing.T) {
		ctx := timeout(t, 20*time.Second)
		sendErr := make(chan error, 1)
		go func() {
			sendErr <- runClient(t, ctx, testClientOptions(true, relay, testRelayPassword, "mike-bravo-charlie"))
		}()
		time.Sleep(500 * time.Millisecond)
		opts := testClientOptions(false, relay, testRelayPassword, "mike-delta-echo")
		opts.DisableLocal = false
		recv, secured := runClientState(t, ctx, opts)
		wantCode(t, "receive", unsecuredDrop(recv, secured, false), codeWrongCode)
		wantCode(t, "send", <-sendErr, codeWrongCode)
	})

	t.Run("local cancel", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		time.AfterFunc(500*time.Millisecond, cancel)
		err := runClient(t, ctx, testClientOptions(false, relay, testRelayPassword, "lima-bravo-charlie"))
		wantCode(t, "receive", err, codeCancelled)
	})

	// The receiver's local probe (sent only with LAN on) waits 5 s for the
	// sender (localProbeReadTimeout in croc.go). A sender inside that window
	// completes the transfer; with none, the receiver fails on its own.
	t.Run("receiver joined before the sender", func(t *testing.T) {
		recv := testClientOptions(false, relay, testRelayPassword, "oscar-bravo-charlie")
		recv.DisableLocal = false
		started := time.Now()
		err := runClient(t, timeout(t, 20*time.Second), recv)
		wantCode(t, "receive", err, codeJoinedEarly)
		if waited := time.Since(started); waited < 4*time.Second {
			t.Errorf("receiver failed after %v, want croc's 5 s probe window", waited)
		}
	})

	// A public-pool receive (RelayCandidates set, as buildCrocOptions does)
	// asks each candidate relay for a sender in turn, 3 s each, LAN on or off.
	relay2 := startTestRelay(t)
	candidates := func(o croc.Options, lan bool) croc.Options {
		o.DisableLocal = !lan
		o.RelayCandidates = []string{relay, relay2}
		return o
	}
	for _, lan := range []bool{false, true} {
		t.Run(fmt.Sprintf("candidates: receiver joined before the sender, LAN %v", lan), func(t *testing.T) {
			recv := candidates(testClientOptions(false, relay, testRelayPassword, "quebec-bravo-charlie"), lan)
			wantCode(t, "receive", runClient(t, timeout(t, 30*time.Second), recv), codeJoinedEarly)
		})
		t.Run(fmt.Sprintf("candidates: wrong code in the same room, LAN %v", lan), func(t *testing.T) {
			ctx := timeout(t, 30*time.Second)
			sendErr := make(chan error, 1)
			go func() {
				sendErr <- runClient(t, ctx, testClientOptions(true, relay, testRelayPassword, fmt.Sprintf("romeo-bravo-%v", lan)))
			}()
			time.Sleep(500 * time.Millisecond)
			recv, secured := runClientState(t, ctx, candidates(testClientOptions(false, relay, testRelayPassword, fmt.Sprintf("romeo-delta-%v", lan)), lan))
			wantCode(t, "receive", unsecuredDrop(recv, secured, false), codeWrongCode)
			wantCode(t, "send", <-sendErr, codeWrongCode)
		})
	}

	// The sender is on the second candidate, where an older pool mapped the code.
	t.Run("candidates: sender on an older pool's relay", func(t *testing.T) {
		t.Chdir(t.TempDir()) // the receive writes f.txt into the working directory
		ctx := timeout(t, 30*time.Second)
		sendErr := make(chan error, 1)
		go func() {
			sendErr <- runClient(t, ctx, testClientOptions(true, relay2, testRelayPassword, "sierra-bravo-charlie"))
		}()
		time.Sleep(500 * time.Millisecond)
		if err := runClient(t, ctx, candidates(testClientOptions(false, relay, testRelayPassword, "sierra-bravo-charlie"), false)); err != nil {
			t.Errorf("receive: %v", err)
		}
		if err := <-sendErr; err != nil {
			t.Errorf("send: %v", err)
		}
	})

	t.Run("sender inside the receiver's probe window", func(t *testing.T) {
		t.Chdir(t.TempDir()) // the receive writes f.txt into the working directory
		recv := testClientOptions(false, relay, testRelayPassword, "papa-bravo-charlie")
		recv.DisableLocal = false
		recvErr := make(chan error, 1)
		go func() { recvErr <- runClient(t, timeout(t, 20*time.Second), recv) }()
		time.Sleep(1500 * time.Millisecond)
		if err := runClient(t, timeout(t, 20*time.Second), testClientOptions(true, relay, testRelayPassword, "papa-bravo-charlie")); err != nil {
			t.Errorf("send: %v", err)
		}
		if err := <-recvErr; err != nil {
			t.Errorf("receive: %v", err)
		}
	})

	// croc's sender does not check its own text cap; the receiver refuses the
	// offer, and the sender sees that as a decline.
	t.Run("text over croc's 1 MiB limit", func(t *testing.T) {
		ctx := timeout(t, 20*time.Second)
		f := filepath.Join(t.TempDir(), "text.txt")
		if err := os.WriteFile(f, bytes.Repeat([]byte("a"), 2<<20), 0o644); err != nil {
			t.Fatal(err)
		}
		files, empty, folders, err := croc.GetFilesInfo([]string{f}, false, false, nil)
		if err != nil {
			t.Fatal(err)
		}
		send := testClientOptions(true, relay, testRelayPassword, "quebec-bravo-charlie")
		send.SendingText = true
		sendErr := make(chan error, 1)
		go func() {
			c, err := croc.NewCtx(ctx, send)
			if err != nil {
				sendErr <- err
				return
			}
			sendErr <- c.Send(files, empty, folders)
		}()
		time.Sleep(500 * time.Millisecond)
		recv := runClient(t, ctx, testClientOptions(false, relay, testRelayPassword, "quebec-bravo-charlie"))
		wantCode(t, "receive", recv, codeTextTooLong)
		wantCode(t, "send", <-sendErr, codeDeclined)
	})

	// Through croc's control-connection call, the one its clients use.
	t.Run("room full", func(t *testing.T) {
		for i := range 2 {
			c, _, _, _, err := tcp.ConnectToTCPServerControl(relay, testRelayPassword, "mike", 5*time.Second)
			if err != nil {
				t.Fatalf("peer %d: %v", i, err)
			}
			t.Cleanup(c.Close)
		}
		_, _, _, _, err := tcp.ConnectToTCPServerControl(relay, testRelayPassword, "mike", 5*time.Second)
		wantCode(t, "third peer", err, codeRoomFull)
	})
}

// Errors croc only produces with a peer we cannot run in-process (a v10 peer,
// a question answered no) or at an exact network moment. The text is copied
// from croc v11.7.5; verify-interop.sh covers the first three and the two
// verification refusals end to end.
func TestClassifyCrocErrorText(t *testing.T) {
	cases := []struct {
		err  error
		want string
	}{
		{errors.New("pake not successful: peer uses unsupported PAKE protocol version 0; upgrade both croc clients"), codePeerVersion},
		{errors.New("peer error: refusing files"), codeDeclined},
		{errors.New("refused files"), codeRefused},
		{errors.New("text transfer size must be between 1 byte and 1 MiB: 2097152"), codeTextTooLong},
		{fmt.Errorf("could not connect: %w", tcp.ErrAdmissionLimited), codeRelayUnreachable},
		{fmt.Errorf("data path: %w", croc.ErrDERPConnection), codeRelayUnreachable},
		{fmt.Errorf("transfer disconnected: %w", io.ErrUnexpectedEOF), codeConnectionLost},
		{fmt.Errorf("write: %w", syscall.EPIPE), codeConnectionLost},
		{errors.New("transfer disconnected after 3 reconnect attempts: missing reconnect room"), codeConnectionLost},
		{context.Canceled, codeCancelled},
		{errors.New("local discovery failed: read tcp 127.0.0.1:60003->127.0.0.1:59988: i/o timeout"), codeJoinedEarly},
		{fmt.Errorf("local discovery failed: %w", io.EOF), codeWrongCode},
		{errors.New("dial tcp 192.0.2.1:9009: i/o timeout"), codeRelayUnreachable},
		{errors.New(`received archive "a.zip" failed validation or extraction (archive retained): zip: not a valid zip file`), codeOther},
		{errors.New("SAS verification refused"), codeVerifyRefused},
		{errors.New("peer refused SAS verification"), codeVerifyDeclined},
		{errors.New("--confirm requires SAS support; upgrade both croc clients"), codeVerifyUnsupported},
		{errors.New("SAS commitment mismatch"), codeVerifyFailed},
		{errors.New("SAS initialization/reveal timed out"), codeVerifyFailed},
		{errors.New("unexpected SAS reveal"), codeVerifyFailed},
		{errors.New("transfer message before SAS verification completed"), codeVerifyFailed},
	}
	for _, c := range cases {
		if got := classify(c.err); got != c.want {
			t.Errorf("classify(%q) = %s, want %s", c.err, got, c.want)
		}
	}
}

func TestNoPublicRelayHasItsOwnCode(t *testing.T) {
	t.Cleanup(forgetPublicRelay)
	forgetPublicRelay()
	down := func(context.Context, string, time.Duration) (time.Duration, error) {
		return 0, errors.New("unreachable")
	}
	_, err := generatePublicCode(context.Background(), down, false, wantPool)
	wantCode(t, "generatePublicCode", fmt.Errorf("could not generate code phrase: %w", err), codeNoPublicRelay)
}

func decodeFailure(t *testing.T, payload string) failure {
	t.Helper()
	var keys map[string]any
	if err := json.Unmarshal([]byte(payload), &keys); err != nil {
		t.Fatalf("payload %q is not JSON: %v", payload, err)
	}
	assertKeys(t, keys, "code", "message")
	var f failure
	_ = json.Unmarshal([]byte(payload), &f)
	return f
}

func TestRunReportsFailurePayload(t *testing.T) {
	d := &errorDelegate{}
	pollDone := make(chan struct{})
	close(pollDone)
	s := &session{delegate: d, done: make(chan struct{}), pollDone: pollDone}

	wd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	// run restores the working directory; a throwaway dir here would leave the
	// whole test binary in a deleted cwd.
	s.run(func() error { return errors.New("peer error: refusing files") }, wd, func() {})

	if len(d.errors) != 1 {
		t.Fatalf("OnError calls = %v, want one", d.errors)
	}
	if f := decodeFailure(t, d.errors[0]); f.Code != codeDeclined || f.Message != "peer error: refusing files" {
		t.Errorf("payload = %+v", f)
	}
}

// Only a receive the user accepted reports this side's refusal as
// connectionLost: it can only come from a reconnect's re-ask. A sender keeps
// its refusal codes after confirming its Ask.
func TestRunRefusalAfterAccept(t *testing.T) {
	wd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name           string
		sender, offer  bool
		xferErr, wantC string
	}{
		{"receive after accept", false, true, "refused files", codeConnectionLost},
		{"receive before accept", false, false, "refused files", codeRefused},
		{"send after Ask confirm, own refusal", true, true, "refused files", codeRefused},
		{"send after Ask confirm, peer refusal", true, true, "peer error: refusing files", codeDeclined},
	} {
		t.Run(tc.name, func(t *testing.T) {
			d := &errorDelegate{}
			pollDone := make(chan struct{})
			close(pollDone)
			s := &session{delegate: d, sender: tc.sender, done: make(chan struct{}), pollDone: pollDone}
			if tc.offer {
				s.offer.Store(&croc.Question{})
			}
			s.run(func() error { return errors.New(tc.xferErr) }, wd, func() {})
			if len(d.errors) != 1 {
				t.Fatalf("OnError calls = %v, want one", d.errors)
			}
			if f := decodeFailure(t, d.errors[0]); f.Code != tc.wantC {
				t.Errorf("code = %s, want %s", f.Code, tc.wantC)
			}
		})
	}
}

// Words nobody saw make croc refuse: that is a failed verification, not the
// user saying they do not match.
func TestRunRefusalWithBrokenVerify(t *testing.T) {
	wd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	d := &errorDelegate{}
	pollDone := make(chan struct{})
	close(pollDone)
	s := &session{delegate: d, done: make(chan struct{}), pollDone: pollDone}
	s.verifyBroken.Store(true)
	s.run(func() error { return errors.New("SAS verification refused") }, wd, func() {})
	if len(d.errors) != 1 {
		t.Fatalf("OnError calls = %v, want one", d.errors)
	}
	if f := decodeFailure(t, d.errors[0]); f.Code != codeVerifyFailed {
		t.Errorf("code = %s, want %s", f.Code, codeVerifyFailed)
	}
}

func TestReportPanicPayloadIsOther(t *testing.T) {
	d := &errorDelegate{}
	reportPanic(&session{delegate: d}, "boom")
	if len(d.errors) != 1 {
		t.Fatalf("OnError calls = %v, want one", d.errors)
	}
	if f := decodeFailure(t, d.errors[0]); f.Code != codeOther || !strings.HasPrefix(f.Message, "croc panic: boom") {
		t.Errorf("payload = %+v", f)
	}
}

// syncBuffer lets a test read the log while Respond's goroutine may still write it.
type syncBuffer struct {
	mu sync.Mutex
	b  strings.Builder
}

func (w *syncBuffer) Write(p []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.b.Write(p)
}

func (w *syncBuffer) String() string {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.b.String()
}

// A panic in Cancel or Respond is logged and never reaches OnError: the
// transfer still runs, and run owns its single final event.
func TestTransferCallPanicIsLoggedNotReported(t *testing.T) {
	var logged syncBuffer
	log.SetOutput(&logged)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	d := &errorDelegate{}
	// No ctxCancel, so cancel() panics; a nil session makes respond() panic.
	(&Transfer{s: &session{delegate: d}}).Cancel()
	(&Transfer{}).Respond(true, "")

	deadline := time.Now().Add(5 * time.Second)
	for strings.Count(logged.String(), "crocmobile: panic in ") < 2 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	for _, where := range []string{"Cancel", "Respond"} {
		if !strings.Contains(logged.String(), "crocmobile: panic in "+where+":") {
			t.Errorf("log lacks a %s panic entry:\n%s", where, logged.String())
		}
	}
	if len(d.errors) != 0 {
		t.Errorf("OnError calls = %v, want none", d.errors)
	}
}

func TestStartErrorsCarryPayload(t *testing.T) {
	_, err := StartReceive("short", &Options{}, &errorDelegate{})
	if err == nil {
		t.Fatal("StartReceive with a short code: want error")
	}
	if f := decodeFailure(t, err.Error()); f.Code != codeOther || !strings.Contains(f.Message, "too short") {
		t.Errorf("payload = %+v", f)
	}
	if startError(nil) != nil {
		t.Error("startError(nil) != nil")
	}
}

// failureCodes returns the values of the code* constants in errors.go.
func failureCodes(tb testing.TB) []string {
	tb.Helper()
	file, err := parser.ParseFile(token.NewFileSet(), "errors.go", nil, 0)
	if err != nil {
		tb.Fatal(err)
	}
	var codes []string
	for _, decl := range file.Decls {
		gen, ok := decl.(*ast.GenDecl)
		if !ok || gen.Tok != token.CONST {
			continue
		}
		for _, spec := range gen.Specs {
			vs := spec.(*ast.ValueSpec)
			if !strings.HasPrefix(vs.Names[0].Name, "code") {
				continue
			}
			value, err := strconv.Unquote(vs.Values[0].(*ast.BasicLit).Value)
			if err != nil {
				tb.Fatal(err)
			}
			codes = append(codes, value)
		}
	}
	return codes
}

// The Swift side decodes an unknown code as .other, so a Go code missing from
// EngineFailure.Code, or a typo in either list, would ship as generic copy
// without any failure.
func TestFailureCodesMatchSwift(t *testing.T) {
	src, err := os.ReadFile("../CrocKit/Sources/CrocKit/Models.swift")
	if err != nil {
		t.Fatal(err)
	}
	block := regexp.MustCompile(`(?s)enum Code: String.*?\n    \}\n`).Find(src)
	if block == nil {
		t.Fatal("EngineFailure.Code not found in Models.swift")
	}
	var swift []string
	for _, m := range regexp.MustCompile(`(?m)^\s+case ([A-Za-z, ]+)$`).FindAllSubmatch(block, -1) {
		for _, name := range strings.Split(string(m[1]), ",") {
			swift = append(swift, strings.TrimSpace(name))
		}
	}
	// invalidFileName is set by CrocEngine and never crosses the bridge.
	swift = slices.DeleteFunc(swift, func(c string) bool { return c == "invalidFileName" })

	got, want := slices.Clone(failureCodes(t)), slices.Clone(swift)
	slices.Sort(got)
	slices.Sort(want)
	if !slices.Equal(got, want) {
		t.Errorf("Go failure codes %v differ from EngineFailure.Code %v", got, want)
	}
}

func FuzzClassify(f *testing.F) {
	for _, s := range []string{
		"pake not successful: peer uses unsupported PAKE protocol version 0",
		"peer error: refusing files", "refused files", "room full", "bad password",
		"could not connect to relay", "transfer disconnected", "unexpected EOF", "",
	} {
		f.Add(s)
	}
	codes := failureCodes(f)
	f.Fuzz(func(t *testing.T, msg string) {
		err := errors.New(msg)
		got := classify(err)
		if !slices.Contains(codes, got) {
			t.Fatalf("classify(%q) = %q, not a known failure code", msg, got)
		}
		if classify(err) != got {
			t.Fatalf("classify(%q) is not deterministic", msg)
		}
		// Wrapping must not change the code: the app relies on errors.As/Is and
		// on text matching seeing through croc's own wrapping.
		if w := classify(fmt.Errorf("wrapped: %w", err)); w != got && w != codeCancelled {
			t.Fatalf("classify(wrapped %q) = %s, want %s", msg, w, got)
		}
		// A coded error carries its code regardless of its text.
		if c := classify(&codedError{codeInvalidSetting, err}); c != codeInvalidSetting {
			t.Fatalf("classify(coded, %q) = %s, want %s", msg, c, codeInvalidSetting)
		}
		// The failure payload must round-trip through JSON for any message.
		var f failure
		if jerr := json.Unmarshal([]byte(errorJSON(err)), &f); jerr != nil || f.Code != got {
			t.Fatalf("errorJSON(%q) decoded to %+v, %v; want code %s", msg, f, jerr, got)
		}
	})
}

func TestSetTempDirPointsOsTempDirAtIt(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("TMPDIR", "/before") // restores the original after the test
	SetTempDir(dir)
	if got := os.TempDir(); got != dir {
		t.Errorf("os.TempDir() = %q, want %q", got, dir)
	}
}

package transfer

import (
	"crypto/tls"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"testing"

	"easysend/internal/protocol"
	"easysend/internal/security"
)

func newIdentity(t *testing.T) *security.Identity {
	t.Helper()
	identity, err := security.LoadOrCreate(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	return identity
}

// 보내는 쪽이 제시한 인증서와 바디에 적은 지문에 따라 새 기기 표시와 신뢰 목록이 정해진다 (4.4)
func TestSenderIdentity(t *testing.T) {
	known, unknown := newIdentity(t), newIdentity(t)
	cases := []struct {
		name       string
		certs      []tls.Certificate
		claimed    string
		wantStatus int
		wantAsked  []bool // 승인 창이 뜰 때마다 전달된 isNewDevice
		wantTrust  bool   // 끝난 뒤 unknown이 신뢰 목록에 있는지
	}{
		{"아는 기기", []tls.Certificate{known.Certificate}, known.Fingerprint, 200, []bool{false}, false},
		{"처음 보는 기기", []tls.Certificate{unknown.Certificate}, unknown.Fingerprint, 200, []bool{true}, true},
		{"다른 기기의 지문", []tls.Certificate{unknown.Certificate}, known.Fingerprint, 403, nil, false},
		{"인증서 없이 아는 지문", nil, known.Fingerprint, 200, []bool{true}, false},
		{"인증서 없이 처음 보는 지문", nil, unknown.Fingerprint, 200, []bool{true}, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			trust, err := security.OpenTrustStore(t.TempDir())
			if err != nil {
				t.Fatal(err)
			}
			if err := trust.Add(known.Fingerprint, "known"); err != nil {
				t.Fatal(err)
			}
			var asked []bool
			rx := newIdentity(t)
			receiver := NewReceiver(rx, trust, t.TempDir(), protocol.DeviceInfo{Fingerprint: rx.Fingerprint},
				func(_ protocol.PrepareUploadRequest, isNewDevice bool) bool {
					asked = append(asked, isNewDevice)
					return true
				}, nil)
			if err := receiver.Start(); err != nil {
				t.Fatal(err)
			}
			sender := &Sender{
				addr:   fmt.Sprintf("127.0.0.1:%d", receiver.Port),
				client: clientFor(rx.Fingerprint, nil, c.certs),
				self:   protocol.DeviceInfo{Alias: "tx", Fingerprint: c.claimed},
			}

			_, err = sender.PrepareUpload(map[string]protocol.FileMeta{"f1": {Name: "x", Size: 1}})

			status := http.StatusOK
			var statusErr *StatusError
			if errors.As(err, &statusErr) {
				status = statusErr.Code
			} else if err != nil {
				t.Fatal(err)
			}
			if status != c.wantStatus {
				t.Errorf("상태 코드 = %d, 기대 %d", status, c.wantStatus)
			}
			if slices.Equal(asked, c.wantAsked) == false {
				t.Errorf("승인 창의 isNewDevice = %v, 기대 %v", asked, c.wantAsked)
			}
			if got := trust.Contains(unknown.Fingerprint); got != c.wantTrust {
				t.Errorf("신뢰 목록에 있음 = %v, 기대 %v", got, c.wantTrust)
			}
		})
	}
}

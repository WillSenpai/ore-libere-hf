package main

import (
	"syscall"
	"testing"
	"unsafe"
)

// La credenziale completa, per scriverla come fa Studio.
type daScrivere struct {
	credenziale
	persistenza, numero uint32
	attributi           uintptr
	alias, utente       *uint16
}

func TestLeggeLaCredenziale(t *testing.T) {
	const voce = "tmdb.Studio (prova addon)"
	if letta := leggiCredenziale(voce); letta != "" {
		t.Fatalf("assente: %q", letta)
	}
	nome, _ := syscall.UTF16PtrFromString(voce)
	token := "eyJ.prova-è"
	unita, _ := syscall.UTF16FromString(token)
	c := daScrivere{persistenza: 1, utente: nome}
	c.tipo, c.nome = 1, nome
	c.lunghezza = uint32(2 * (len(unita) - 1))
	c.contenuto = (*byte)(unsafe.Pointer(&unita[0]))
	if ok, _, err := advapi.NewProc("CredWriteW").Call(uintptr(unsafe.Pointer(&c)), 0); ok == 0 {
		t.Fatal(err)
	}
	defer advapi.NewProc("CredDeleteW").Call(uintptr(unsafe.Pointer(nome)), 1, 0)
	if letta := leggiCredenziale(voce); letta != token {
		t.Fatalf("letta %q", letta)
	}
}

func TestAvvioConWindows(t *testing.T) {
	if avvioAttivo() {
		t.Skip("avvio già impostato su questo computer")
	}
	if err := impostaAvvio(true); err != nil || !avvioAttivo() {
		t.Fatalf("non impostato: %v", err)
	}
	if err := impostaAvvio(false); err != nil || avvioAttivo() {
		t.Fatalf("non tolto: %v", err)
	}
}

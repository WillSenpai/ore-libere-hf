package main

import (
	"os"
	"os/exec"
	"syscall"
	"unicode/utf16"
	"unsafe"
)

const avvioPossibile = true

var (
	advapi   = syscall.NewLazyDLL("advapi32.dll")
	credRead = advapi.NewProc("CredReadW")
	credFree = advapi.NewProc("CredFree")
)

// credenziale è l'inizio della struttura CREDENTIALW, fino al contenuto.
type credenziale struct {
	flags, tipo    uint32
	nome, commento *uint16
	scritta        syscall.Filetime
	lunghezza      uint32
	contenuto      *byte
}

// chiaveDiStudio legge il token dove lo salva Studio (core/src/segreti.rs).
func chiaveDiStudio() string { return leggiCredenziale("tmdb.Studio") }

func leggiCredenziale(voce string) string {
	nome, _ := syscall.UTF16PtrFromString(voce)
	var c *credenziale
	const generica = 1
	ok, _, _ := credRead.Call(uintptr(unsafe.Pointer(nome)), generica, 0, uintptr(unsafe.Pointer(&c)))
	if ok == 0 || c == nil {
		return ""
	}
	defer credFree.Call(uintptr(unsafe.Pointer(c)))
	if c.contenuto == nil {
		return ""
	}
	testo := unsafe.Slice(c.contenuto, c.lunghezza)
	unita := make([]uint16, len(testo)/2)
	for i := range unita {
		unita[i] = uint16(testo[2*i]) | uint16(testo[2*i+1])<<8
	}
	return string(utf16.Decode(unita))
}

const (
	registro = `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
	nomeVoce = "Studio Catalogo"
)

func reg(argomenti ...string) error {
	c := exec.Command("reg.exe", argomenti...)
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	return c.Run()
}

func avvioAttivo() bool { return reg("query", registro, "/v", nomeVoce) == nil }

func impostaAvvio(attivo bool) error {
	if !attivo {
		return reg("delete", registro, "/v", nomeVoce, "/f")
	}
	programma, err := os.Executable()
	if err != nil {
		return err
	}
	return reg("add", registro, "/v", nomeVoce, "/t", "REG_SZ", "/d", `"`+programma+`" `+opzioneSilenziosa, "/f")
}

func apri(pagina string) {
	_ = exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", pagina).Start()
}

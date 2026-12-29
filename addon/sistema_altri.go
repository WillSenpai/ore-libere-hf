//go:build !windows

package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
)

const avvioPossibile = false

// chiaveDiStudio legge il file in cui Studio salva il token su Linux.
func chiaveDiStudio() string {
	cartella := os.Getenv("STUDIO_DATI")
	if cartella == "" {
		dati := os.Getenv("XDG_DATA_HOME")
		if dati == "" {
			dati = filepath.Join(os.Getenv("HOME"), ".local/share")
		}
		cartella = filepath.Join(dati, "studio")
	}
	t, _ := os.ReadFile(filepath.Join(cartella, "token-tmdb"))
	return string(t)
}

func avvioAttivo() bool { return false }

func impostaAvvio(bool) error { return errors.New("disponibile solo su Windows") }

func apri(pagina string) { _ = exec.Command("xdg-open", pagina).Start() }

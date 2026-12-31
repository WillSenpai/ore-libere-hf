// Il client WireGuard di Studio per la TV: un tunnel nello spazio utente e due
// proxy locali, HTTP e SOCKS5.
//
// Il programma già pronto della stessa libreria dentro un'app Android non
// parte: chiama landlock, che per le app è vietato, e ascolta i cambi di rotta,
// vietato da Android 11. Qui si fa lo stesso lavoro senza queste due cose.
package main

import (
	"errors"
	"io"
	"log"
	"os"
	"sync"

	"github.com/windtf/wireproxy"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// Le rotte si ascoltano solo con il tipo predefinito: avvolto, non più.
type trasporto struct{ conn.Bind }

func avvia(file string) error {
	conf, err := wireproxy.ParseConfig(file)
	if err != nil {
		return err
	}
	dati, err := wireproxy.CreateIPCRequest(conf.Device)
	if err != nil {
		return err
	}
	if len(dati.DNS) == 0 {
		// I nomi si chiederebbero alla rete di casa, fuori dal tunnel.
		return errors.New("manca il DNS")
	}
	tun, rete, err := netstack.CreateNetTUN(dati.DeviceAddr, dati.DNS, dati.MTU)
	if err != nil {
		return err
	}
	dev := device.NewDevice(
		tun, trasporto{conn.NewDefaultBind()}, device.NewLogger(device.LogLevelSilent, ""))
	if err := dev.IpcSet(dati.IpcRequest); err != nil {
		return err
	}
	if err := dev.Up(); err != nil {
		return err
	}
	conf.Resolve.ResolveStrategy = "ipv6"
	for _, a := range dati.DeviceAddr {
		if a.Is4() {
			conf.Resolve.ResolveStrategy = "ipv4"
		}
	}
	tunnel := &wireproxy.VirtualTun{
		Tnet:           rete,
		Dev:            dev,
		Conf:           conf.Device,
		ResolveConfig:  conf.Resolve,
		PingRecord:     map[string]uint64{},
		PingRecordLock: new(sync.Mutex),
	}
	for _, r := range conf.Routines {
		go r.SpawnRoutine(tunnel)
	}
	return nil
}

func main() {
	if len(os.Args) != 2 {
		log.Fatal("uso: studio-vpn CONFIGURAZIONE")
	}
	if err := avvia(os.Args[1]); err != nil {
		log.Fatal(err)
	}
	// La libreria annota i nomi dei server cercati: non devono restare in giro.
	log.SetOutput(io.Discard)
	// Si chiude quando si chiude l'ingresso, cioè insieme a Studio.
	_, _ = io.Copy(io.Discard, os.Stdin)
}

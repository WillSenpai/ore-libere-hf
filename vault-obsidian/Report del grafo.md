# Graph Report - Studio  (2026-12-28)

## Corpus Check
- cluster-only mode — file stats not available

## Summary
- 3914 nodes · 6498 edges · 155 communities (102 shown, 53 thin omitted)
- Extraction: 98% EXTRACTED · 2% INFERRED · 0% AMBIGUOUS · INFERRED: 111 edges (avg confidence: 0.84)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `34c84688`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- Community 0
- Community 1
- Community 2
- Community 3
- Community 4
- Community 5
- Community 6
- Community 7
- Community 8
- Community 9
- Community 10
- Community 11
- Community 12
- Community 13
- Community 14
- Community 15
- Community 16
- Community 17
- Community 18
- Community 19
- Community 20
- Community 21
- Community 22
- Community 23
- Community 24
- Community 25
- Community 26
- Community 27
- Community 28
- Community 29
- Community 30
- Community 31
- Community 32
- Community 33
- Community 34
- Community 35
- Community 36
- Community 37
- Community 38
- Community 39
- Community 40
- Community 41
- Community 42
- Community 43
- Community 44
- Community 45
- Community 46
- Community 47
- Community 48
- Community 49
- Community 50
- Community 51
- Community 52
- Community 53
- Community 54
- Community 55
- Community 56
- Community 57
- Community 58
- Community 59
- Community 60
- Community 61
- Community 62
- Community 63
- Community 64
- Community 65
- Community 66
- Community 67
- Community 68
- Community 69
- Community 70
- Community 71
- Community 72
- Community 73
- Community 74
- Community 75
- Community 76
- Community 77
- Community 78
- Community 79
- Community 80
- Community 81
- Community 82
- Community 83
- Community 84
- Community 85
- Community 86
- Community 87
- Community 88
- Community 89
- Community 90
- Community 91
- Community 92
- Community 93
- Community 94
- Community 95
- Community 96
- Community 97
- Community 98
- Community 99
- Community 100
- Community 101
- Community 102
- Community 103
- Community 104
- Community 105
- Community 106
- Community 107
- Community 108
- Community 109
- Community 110
- Community 111
- Community 112
- Community 113
- Community 114
- Community 115
- Community 116
- Community 117
- Community 118
- Community 119
- Community 120
- Community 121
- Community 122
- Community 123
- Community 124
- Community 125
- Community 126
- Community 127
- Community 128
- Community 129
- Community 130
- Community 131
- Community 132
- Community 133
- Community 154

## God Nodes (most connected - your core abstractions)
1. `_` - 209 edges
2. `Risultato` - 195 edges
3. `()` - 79 edges
4. `Catalogo` - 59 edges
5. `pde_ffi_dispatcher_primary_impl()` - 56 edges
6. `Esito` - 51 edges
7. `Win32Window` - 48 edges
8. `Archivio` - 46 edges
9. `Studio` - 45 edges
10. `Win32Window` - 39 edges

## Surprising Connections (you probably didn't know these)
- `wWinMain()` --calls--> `CreateAndAttachConsole()`  [INFERRED]
  prototipi/player_desktop/windows/runner/main.cpp → prototipi/player_desktop/windows/runner/utils.cpp
- `VideoWindow::SyncOverlay()` --references--> `Win32Window`  [INFERRED]
  prototipi/player_desktop/windows/runner/video_window.cpp → prototipi/player_desktop/windows/runner/win32_window.h
- `VideoWindow::SyncOverlay()` --references--> `Win32Window`  [INFERRED]
  app/windows/runner/video_window.cpp → app/windows/runner/win32_window.h
- `FlutterWindow::OnCreate()` --calls--> `RegisterPlugins()`  [INFERRED]
  prototipi/player_desktop/windows/runner/flutter_window.cpp → prototipi/player_desktop/windows/flutter/generated_plugin_registrant.cc
- `FlutterWindow::OnCreate()` --calls--> `RegisterPlugins()`  [INFERRED]
  app/windows/runner/flutter_window.cpp → app/windows/flutter/generated_plugin_registrant.cc

## Import Cycles
- 3-file cycle: `core/src/catalogo.rs -> core/src/nomi.rs -> core/src/lib.rs -> core/src/catalogo.rs`
- 3-file cycle: `core/src/catalogo.rs -> core/src/segreti.rs -> core/src/lib.rs -> core/src/catalogo.rs`
- 3-file cycle: `core/src/lib.rs -> core/src/servizi/mod.rs -> core/src/segreti.rs -> core/src/lib.rs`
- 4-file cycle: `core/src/catalogo.rs -> core/src/libreria.rs -> core/src/nomi.rs -> core/src/lib.rs -> core/src/catalogo.rs`
- 4-file cycle: `core/src/archivio.rs -> core/src/nomi.rs -> core/src/lib.rs -> core/src/catalogo.rs -> core/src/archivio.rs`
- 4-file cycle: `core/src/catalogo.rs -> core/src/servizi/mod.rs -> core/src/segreti.rs -> core/src/lib.rs -> core/src/catalogo.rs`

## Communities (155 total, 53 thin omitted)

### Community 0 - "Community 0"
Cohesion: 0.01
Nodes (352): abbina, aggiornaHome, aggiornaLibreria, aggiornaTv, aggiungiCanale, aggiungiCartella, aggiungiListaTv, annullaAccesso (+344 more)

### Community 1 - "Community 1"
Cohesion: 0.01
Nodes (195): dco_decode_addon, dco_decode_Auto_Owned_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio, dco_decode_Auto_Ref_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio, dco_decode_bool, dco_decode_box_autoadd_addon, dco_decode_box_autoadd_f_64, dco_decode_box_autoadd_i_64, dco_decode_box_autoadd_programma (+187 more)

### Community 2 - "Community 2"
Cohesion: 0.01
Nodes (194): _, dco_decode_addon, dco_decode_Auto_Owned_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio, dco_decode_Auto_Ref_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio, dco_decode_bool, dco_decode_box_autoadd_addon, dco_decode_box_autoadd_f_64, dco_decode_box_autoadd_i_64 (+186 more)

### Community 3 - "Community 3"
Cohesion: 0.04
Nodes (32): bool, f64, i32, i64, Option<crate::tv::Programma>, Option<f64>, Option<i64>, Option<String> (+24 more)

### Community 4 - "Community 4"
Cohesion: 0.02
Nodes (89): _alternaPannello, alternaPreferito, _annuncia, _annuncio, _apriCanale, _apriVideo, _ascolta, _ascolti (+81 more)

### Community 5 - "Community 5"
Cohesion: 0.03
Nodes (79): _FinestraState, _aggiungi, altezza, _anteprima, avanzamentoDi, _Azione, build, _cambiaCategoria (+71 more)

### Community 6 - "Community 6"
Cohesion: 0.06
Nodes (62): Addon, anno(), CACHE_CATALOGHI, CACHE_FLUSSI, CACHE_MANIFEST, CACHE_META, canali(), cataloghi() (+54 more)

### Community 7 - "Community 7"
Cohesion: 0.03
Nodes (72): alternaMuto, _apriLettore, _ascolto, attiva, avvia, avviso, _azzeraParametri, _base (+64 more)

### Community 8 - "Community 8"
Cohesion: 0.03
Nodes (63): addon, aggiorna, aggiornaApp, aggiornamento, _aggiornaTv, aggiungiAddon, anteprima, _apri (+55 more)

### Community 9 - "Community 9"
Cohesion: 0.05
Nodes (30): Numbers(), Win32Window::Destroy(), Win32Window::GetClientArea(), Win32Window::GetHandle(), Win32Window::MinPipWidth(), Win32Window::OnCreate(), Win32Window::OnDestroy(), Win32Window::Show() (+22 more)

### Community 10 - "Community 10"
Cohesion: 0.03
Nodes (59): abbina, addonsStremio, aggiornaHome, aggiornaLibreria, aggiornaTv, aggiungiCanale, aggiungiCartella, aggiungiListaTv (+51 more)

### Community 11 - "Community 11"
Cohesion: 0.08
Nodes (9): Catalogo, Chiave, Orologio, righe_iniziali(), Catalogo, espandi(), leggi_lista(), leggi_origine() (+1 more)

### Community 12 - "Community 12"
Cohesion: 0.06
Nodes (25): FlutterWindow::OnCreate(), Win32Window::Destroy(), Win32Window::GetClientArea(), Win32Window::GetHandle(), Win32Window::OnCreate(), Win32Window::OnDestroy(), Win32Window::Show(), Win32Window::ToggleFullscreen() (+17 more)

### Community 13 - "Community 13"
Cohesion: 0.09
Nodes (8): Archivio, COLONNE, ETA_MASSIMA, GIORNO, MIGRAZIONI, salva(), titolo(), Risultato

### Community 14 - "Community 14"
Cohesion: 0.04
Nodes (50): altezza, _attivo, avanzamento, avvisa, azione, build, Carica, _CaricaState (+42 more)

### Community 15 - "Community 15"
Cohesion: 0.04
Nodes (52): anno, autori, cartelleNonLette, cast, clientId, collegato, daAbbinare, data (+44 more)

### Community 16 - "Community 16"
Cohesion: 0.08
Nodes (24): token_salvato(), blocca(), conserva_e_sostituisce(), Deposito, Memoria, Sistema, elimina(), elimina_breve() (+16 more)

### Community 17 - "Community 17"
Cohesion: 0.05
Nodes (41): VistaAnteprima, GrigliaTitoli, Locandina, Messaggio, _SceltaStream, _addonPerEpisodi, apriDettaglio, AzioniVideo (+33 more)

### Community 18 - "Community 18"
Cohesion: 0.05
Nodes (38): cinemeta, episodiDaTutti, flussiDaTutti, addons, _aggiungi, apriVoceAddon, apriVoceAddonDaLista, _attesa (+30 more)

### Community 19 - "Community 19"
Cohesion: 0.07
Nodes (9): crate::api::Riga, crate::modelli::Dettaglio, crate::modelli::Episodio, crate::modelli::Immagine, crate::servizi::CodiceAccesso, crate::servizi::Fase, crate::stremio::EpisodioAddon, crate::stremio::SorgenteStream (+1 more)

### Community 20 - "Community 20"
Cohesion: 0.05
Nodes (36): Ricevitore, _aperto, _attesa, _attiva, _avanzamento, build, _cambiata, _comandi (+28 more)

### Community 21 - "Community 21"
Cohesion: 0.05
Nodes (39): apri, _base, _canale, _chiave, _chiedi, chiudi, _cifra, _client (+31 more)

### Community 22 - "Community 22"
Cohesion: 0.12
Nodes (3): Archivio, Catalogo, opera()

### Community 23 - "Community 23"
Cohesion: 0.06
Nodes (22): annullabile, _attesa, build, _conferma, createState, dispose, errore, PaginaBenvenuto (+14 more)

### Community 24 - "Community 24"
Cohesion: 0.05
Nodes (38): _accoda, apri, _ascolti, _attesa, _avvia, build, _canale, chiudi (+30 more)

### Community 25 - "Community 25"
Cohesion: 0.05
Nodes (40): concurrency, cancel-in-progress, group, run, GH_REPO, GH_TOKEN, defaults, runs-on (+32 more)

### Community 26 - "Community 26"
Cohesion: 0.15
Nodes (19): accesso_annullato_o_client_id_errato(), attivita(), Banco, EPISODI, FILM, ok(), ORA, riprende_da_un_altro_dispositivo() (+11 more)

### Community 27 - "Community 27"
Cohesion: 0.05
Nodes (34): apri, _arrivo, _attese, _battito, cercaRicevitori, chiudi, _chiusa, collegaA (+26 more)

### Community 28 - "Community 28"
Cohesion: 0.11
Nodes (21): vpn_salvata(), pde_ffi_dispatcher_primary_impl(), pde_ffi_dispatcher_sync_impl(), wire__crate__api__addons_stremio_impl(), wire__crate__api__inizializza_impl(), wire__crate__api__leggi_addon_stremio_impl(), wire__crate__api__Studio_aggiorna_home_impl(), wire__crate__api__Studio_aggiorna_tv_impl() (+13 more)

### Community 29 - "Community 29"
Cohesion: 0.11
Nodes (31): dalla_cartella(), e_un_video(), ESTENSIONI, film(), legge_gli_episodi(), legge_i_film(), leggi(), regex! (+23 more)

### Community 30 - "Community 30"
Cohesion: 0.07
Nodes (11): FlutterWindow::OnDestroy(), EnableTransparency(), FlutterWindow, channel_, flutter_controller_, FlutterWindow::FlutterWindow(), project_, video_ (+3 more)

### Community 31 - "Community 31"
Cohesion: 0.06
Nodes (34): addonsPerTipo, _alcunFiltroAttivo, altezza, anniDi, anno, _attivo, build, _chiaveDoppione (+26 more)

### Community 32 - "Community 32"
Cohesion: 0.06
Nodes (27): _PaginaPlayerState, _aggiorna, _avvia, _avvisi, _azione, build, _controlliVisibili, _controlloVideo (+19 more)

### Community 33 - "Community 33"
Cohesion: 0.10
Nodes (5): ATTESA_MASSIMA, progressiva(), risultati(), TENTATIVI, Tmdb

### Community 34 - "Community 34"
Cohesion: 0.07
Nodes (25): build, _cambiaGenere, _carica, _Continua, createState, _film, _genere, initState (+17 more)

### Community 35 - "Community 35"
Cohesion: 0.06
Nodes (29): ambiente, attesa, cartella, _chiave, _chiudi, collega, ConfigurazioneVpn, disponibile (+21 more)

### Community 36 - "Community 36"
Cohesion: 0.12
Nodes (3): GetCommandLineArguments(), Utf8FromUtf16(), CreateAndAttachConsole()

### Community 37 - "Community 37"
Cohesion: 0.06
Nodes (27): agentePredefinito, avanzamento, cartella, _chiave, clientHttp, daFare, dati, esegui (+19 more)

### Community 38 - "Community 38"
Cohesion: 0.07
Nodes (26): apri, apriDiretta, apriRiquadro, ascoltaPrimoPiano, _canale, chiudi, chiudiRiquadro, controller (+18 more)

### Community 39 - "Community 39"
Cohesion: 0.07
Nodes (18): build, alternaMuto, completa, fatti, ferma, finisce, _Finta, impostaVelocita (+10 more)

### Community 40 - "Community 40"
Cohesion: 0.07
Nodes (21): FormatoNonAdatto, ErroreCast, accesa, _canale, _emittente, _finche, main, _manda (+13 more)

### Community 41 - "Community 41"
Cohesion: 0.07
Nodes (10): e_visto(), elimina_immagini_vecchie(), MASSIMO_CONTINUA, MASSIMO_RICERCA, RICERCHE_INSIEME, TTL_DETTAGLI, TTL_LIBRERIA, TTL_RICERCA (+2 more)

### Community 42 - "Community 42"
Cohesion: 0.07
Nodes (29): concurrency, cancel-in-progress, group, run, jobs, prova, name, on (+21 more)

### Community 43 - "Community 43"
Cohesion: 0.09
Nodes (15): conserva_vpn(), Esito, Studio, wire__crate__api__conserva_vpn_impl(), wire__crate__api__Studio_aggiorna_libreria_impl(), wire__crate__api__Studio_aggiungi_cartella_impl(), wire__crate__api__Studio_canali_impl(), wire__crate__api__Studio_cartelle_impl() (+7 more)

### Community 44 - "Community 44"
Cohesion: 0.08
Nodes (13): App, Avvio, _AvvioState, build, createState, main, opzioni, _pagina (+5 more)

### Community 45 - "Community 45"
Cohesion: 0.07
Nodes (27): dependencies, crypto, cupertino_icons, file_selector, flutter, flutter_rust_bridge, material_ui, media_kit (+19 more)

### Community 46 - "Community 46"
Cohesion: 0.07
Nodes (26): testo(), Errore, AccessoNegato, AccessoServizio, Addon, AddonFormato, AddonNonValido, Attendi (+18 more)

### Community 48 - "Community 48"
Cohesion: 0.07
Nodes (26): agente, aggiornataIl, Canale, canali, conGuida, descrizione, dopo, errore (+18 more)

### Community 49 - "Community 49"
Cohesion: 0.09
Nodes (14): Archivio, Canale, dal_web(), FUTURO, LAVORO, ListaTv, MANUALE, MASSIMO_GUIDA (+6 more)

### Community 50 - "Community 50"
Cohesion: 0.08
Nodes (21): Anteprima, _anteprima, build, _canale, canali, createState, _dettagli, didUpdateWidget (+13 more)

### Community 51 - "Community 51"
Cohesion: 0.08
Nodes (24): _attesa, build, _cambia, _cambiaGenere, _caricaVociAddon, _cerca, createState, dispose (+16 more)

### Community 52 - "Community 52"
Cohesion: 0.08
Nodes (22): Addon, anno, base, CatalogoAddon, EpisodioAddon, externalUrl, generi, hashCode (+14 more)

### Community 53 - "Community 53"
Cohesion: 0.09
Nodes (14): description, main, name, ProcessCommand, run, runCommand, ToolCommandRunner, main (+6 more)

### Community 54 - "Community 54"
Cohesion: 0.15
Nodes (14): create_video_window(), my_application_activate(), my_application_class_init(), my_application_dispose(), my_application_local_command_line(), my_application_shutdown(), my_application_startup(), overlay_destroy_cb() (+6 more)

### Community 55 - "Community 55"
Cohesion: 0.08
Nodes (6): EnableTransparency(), FlutterWindow, channel_, flutter_controller_, project_, video_

### Community 56 - "Community 56"
Cohesion: 0.08
Nodes (14): Controllo, anteprima, canali, categorie, controllo, finto, fonte, impostaGruppiCanale (+6 more)

### Community 57 - "Community 57"
Cohesion: 0.16
Nodes (14): create_video_window(), my_application_activate(), my_application_class_init(), my_application_dispose(), my_application_local_command_line(), my_application_shutdown(), my_application_startup(), overlay_destroy_cb() (+6 more)

### Community 58 - "Community 58"
Cohesion: 0.08
Nodes (15): _addon, addons, crateApiAddonsStremio, crateApiCanaliStremio, crateApiCataloghiStremio, crateApiEpisodiStremio, crateApiFlussiStremio, crateApiLeggiAddonStremio (+7 more)

### Community 59 - "Community 59"
Cohesion: 0.18
Nodes (8): intero(), Istantanea, Scaricato, Sospeso, sospeso(), Cliente, TIPI, applica_sospeso()

### Community 60 - "Community 60"
Cohesion: 0.11
Nodes (6): wWinMain(), GetCommandLineArguments(), Utf8FromUtf16(), VideoWindow::SyncOverlay(), VideoWindow, overlay_

### Community 61 - "Community 61"
Cohesion: 0.09
Nodes (20): Collega, _attesa, _avvia, build, Extension on Servizio, _codice, _CollegaState, createState (+12 more)

### Community 62 - "Community 62"
Cohesion: 0.12
Nodes (6): FlutterWindow::OnCreate(), wWinMain(), CreateAndAttachConsole(), VideoWindow::SyncOverlay(), VideoWindow, overlay_

### Community 63 - "Community 63"
Cohesion: 0.15
Nodes (6): abbina_solo_quando_e_sicuro(), Banco, continua_propone_l_episodio_dopo(), file_e_cartelle_mancanti(), lista_ed_episodi(), senza_rete_la_scansione_vale_e_poi_riprende()

### Community 64 - "Community 64"
Cohesion: 0.11
Nodes (18): ChiaveVisto, Opera, Operazione, Lista, NonVisto, Riproduzione, Visti, attuale() (+10 more)

### Community 65 - "Community 65"
Cohesion: 0.21
Nodes (12): Banco, dettaglio_usa_la_cache_e_resiste_senza_rete(), film(), GIORNO, ok(), ricerca_locale(), riprova_su_429_e_errori_del_server_ma_non_sul_token(), scheda() (+4 more)

### Community 66 - "Community 66"
Cohesion: 0.10
Nodes (17): dopo, formattaTempo, intestazioni, leggi, Motore, mpv, Opzioni, rapporto (+9 more)

### Community 69 - "Community 69"
Cohesion: 0.21
Nodes (14): Banco, canali_inseriti_a_mano(), categoria_e_rimozione_resistono_alla_rilettura(), esportazione_si_reimporta_uguale(), GUIDA, guida_sbagliata_non_toglie_i_canali(), gz(), LISTA (+6 more)

### Community 70 - "Community 70"
Cohesion: 0.10
Nodes (20): dependencies, cupertino_icons, flutter, material_ui, media_kit, media_kit_libs_video, media_kit_video, description (+12 more)

### Community 71 - "Community 71"
Cohesion: 0.12
Nodes (8): (), FLUTTER_RUST_BRIDGE_CODEGEN_CONTENT_HASH, FLUTTER_RUST_BRIDGE_CODEGEN_VERSION, frbgen_studio_rust_arc_decrement_strong_count_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio(), frbgen_studio_rust_arc_increment_strong_count_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio(), rust_arc_decrement_strong_count_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio(), rust_arc_increment_strong_count_RustOpaque_flutter_rust_bridgefor_generatedRustAutoOpaqueInnerStudio(), wire__crate__api__Studio_sincronizza_impl()

### Community 72 - "Community 72"
Cohesion: 0.10
Nodes (14): alternaSchermoIntero, apri, _canale, chiudi, controller, metriche, motore, MotoreVideo (+6 more)

### Community 73 - "Community 73"
Cohesion: 0.11
Nodes (16): aggiornabile, Aggiornamento, cercaAggiornamento, impronta, indirizzo, installa, _installer, leggiRelease (+8 more)

### Community 74 - "Community 74"
Cohesion: 0.18
Nodes (11): addons_stremio(), canali_stremio(), cataloghi_stremio(), episodi_stremio(), flussi_stremio(), inizializza(), leggi_addon_stremio(), wire__crate__api__canali_stremio_impl() (+3 more)

### Community 75 - "Community 75"
Cohesion: 0.12
Nodes (14): Attesa, CodiceAccesso, Credenziali, Fase, Fine, Inizio, Pausa, INDIRIZZO_RITORNO (+6 more)

### Community 76 - "Community 76"
Cohesion: 0.12
Nodes (14): _agente, _canPlayFhd, _expiresSingolo, FlussoEstratto, indirizzo, intestazioni, _masterPlaylist, _oggettoa (+6 more)

### Community 77 - "Community 77"
Cohesion: 0.17
Nodes (11): Dettaglio, .MAX_CAST, Episodio, EsitoLibreria, Interprete, RigaHome, Stagione, StatoServizio (+3 more)

### Community 78 - "Community 78"
Cohesion: 0.13
Nodes (11): first_frame_cb(), method_call_cb(), my_application_init(), _MyApplication, channel, dart_entrypoint_arguments, fullscreen, overlay_window (+3 more)

### Community 79 - "Community 79"
Cohesion: 0.14
Nodes (10): canale, main, _canale, _file, main, _portaLibera, _privataClient, _privataServer (+2 more)

### Community 80 - "Community 80"
Cohesion: 0.13
Nodes (11): first_frame_cb(), method_call_cb(), my_application_init(), _MyApplication, channel, dart_entrypoint_arguments, fullscreen, overlay_window (+3 more)

### Community 81 - "Community 81"
Cohesion: 0.14
Nodes (8): apri, canale, chiudi, esito, fatti, ferma, main, video

### Community 82 - "Community 82"
Cohesion: 0.15
Nodes (8): codice, CodiceAccesso, Fase, hashCode, indirizzo, operator, scadeTra, Servizio

### Community 85 - "Community 85"
Cohesion: 0.29
Nodes (11): impostazioni, righe_home, righe_titoli, righe_titoli_titolo, titoli, titoli_ad, titoli_ai, titoli_au (+3 more)

### Community 86 - "Community 86"
Cohesion: 0.17
Nodes (6): Riga, wire__crate__api__Studio_cerca_impl(), wire__crate__api__Studio_cerca_locale_impl(), wire__crate__api__Studio_home_impl(), wire__crate__api__Studio_libreria_impl(), wire__crate__api__Studio_lista_impl()

### Community 87 - "Community 87"
Cohesion: 0.27
Nodes (5): esegui(), main(), stampa(), USO, url_immagine()

### Community 88 - "Community 88"
Cohesion: 0.22
Nodes (9): ApiResponse, code, data, ErrorResponse, main, message, parseApiResponse, processUserPayload (+1 more)

### Community 89 - "Community 89"
Cohesion: 0.20
Nodes (3): main, main, main

### Community 90 - "Community 90"
Cohesion: 0.20
Nodes (4): wire__crate__api__Studio_annulla_accesso_impl(), wire__crate__api__Studio_attendi_accesso_impl(), wire__crate__api__Studio_collega_impl(), wire__crate__api__Studio_scollega_impl()

### Community 91 - "Community 91"
Cohesion: 0.20
Nodes (4): wire__crate__api__Studio_abbina_impl(), wire__crate__api__Studio_dettaglio_impl(), wire__crate__api__Studio_imposta_lista_impl(), wire__crate__api__Studio_in_lista_impl()

### Community 92 - "Community 92"
Cohesion: 0.22
Nodes (4): main(), my_application_new(), main(), my_application_new()

### Community 93 - "Community 93"
Cohesion: 0.33
Nodes (5): Controlla(), Esito(), Foto(), Testo(), Verdi()

### Community 94 - "Community 94"
Cohesion: 0.28
Nodes (4): scansiona(), Scansione, scegli(), confrontabile()

### Community 95 - "Community 95"
Cohesion: 0.22
Nodes (6): Sorgente, Scopri, Tendenze, Tipo, Film, Serie

### Community 96 - "Community 96"
Cohesion: 0.25
Nodes (3): WindowClassRegistrar, class_registered_, instance_

### Community 97 - "Community 97"
Cohesion: 0.39
Nodes (7): cartelle, lista, stagioni, video, video_cartella, video_guardato, video_titolo

### Community 98 - "Community 98"
Cohesion: 0.57
Nodes (3): elenco(), nomi(), testo()

### Community 99 - "Community 99"
Cohesion: 0.33
Nodes (4): Core, CoreApi, CoreApiImpl, _Finta

### Community 100 - "Community 100"
Cohesion: 0.29
Nodes (6): Immagine, Fotogramma, Poster, PosterGrande, Sfondo, Volto

### Community 101 - "Community 101"
Cohesion: 0.33
Nodes (5): analyzer, exclude, include, linter, rules

### Community 103 - "Community 103"
Cohesion: 0.33
Nodes (5): analyzer, exclude, include, linter, rules

### Community 104 - "Community 104"
Cohesion: 0.60
Nodes (5): Controlla(), Esito(), Foto(), Testo(), Verdi()

### Community 106 - "Community 106"
Cohesion: 0.40
Nodes (4): coda, lista_remota, servizi, visti_remoti

### Community 124 - "Community 124"
Cohesion: 0.83
Nodes (3): canali, liste_tv, programmi

### Community 125 - "Community 125"
Cohesion: 0.50
Nodes (3): Size, height, width

## Knowledge Gaps
- **1903 isolated node(s):** `abbina`, `aggiornaHome`, `aggiornaLibreria`, `aggiornaTv`, `aggiungiCanale` (+1898 more)
  These have ≤1 connection - possible missing edges. (Counts symbols only; 2363 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **53 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `()` connect `Community 71` to `Community 3`, `Community 19`, `Community 28`, `Community 36`, `Community 43`, `Community 67`, `Community 74`, `Community 86`, `Community 90`, `Community 91`, `Community 128`, `Community 129`, `Community 130`, `Community 131`, `Community 132`?**
  _High betweenness centrality (0.142) - this node is a cross-community bridge._
- **What connects `abbina`, `aggiornaHome`, `aggiornaLibreria` to the rest of the system?**
  _1903 weakly-connected nodes found - possible missing edges._
- **Should `Community 0` be split into smaller, more focused modules?**
  _Cohesion score 0.0055248618784530384 - nodes in this community are weakly interconnected._
- **Why does `_` connect `Community 2` to `Community 1`, `Community 10`, `Community 23`, `Community 76`, `Community 82`, `Community 123`, `Community 126`, `Community 127`?**
  _High betweenness centrality (0.109) - this node is a cross-community bridge._
- **Should `Community 1` be split into smaller, more focused modules?**
  _Cohesion score 0.010050251256281407 - nodes in this community are weakly interconnected._
- **Why does `Risultato` connect `Community 13` to `Community 6`, `Community 11`, `Community 16`, `Community 22`, `Community 29`, `Community 33`, `Community 41`, `Community 46`, `Community 49`, `Community 59`, `Community 64`, `Community 67`, `Community 68`, `Community 75`, `Community 77`, `Community 122`?**
  _High betweenness centrality (0.092) - this node is a cross-community bridge._
- **Should `Community 2` be split into smaller, more focused modules?**
  _Cohesion score 0.01015228426395939 - nodes in this community are weakly interconnected._
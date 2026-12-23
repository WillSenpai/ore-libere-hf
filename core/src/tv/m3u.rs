//! Lettura delle liste M3U di canali.

use std::{collections::HashSet, sync::LazyLock};

use regex::Regex;

/// Protocolli che il player accetta. Una lista arriva da fuori: non deve
/// poter indicare file del computer.
const PROTOCOLLI: [&str; 4] = ["http://", "https://", "udp://", "rtp://"];

#[derive(Debug, Default, PartialEq)]
pub(super) struct Lista {
    pub guida: Option<String>,
    pub canali: Vec<Voce>,
}

#[derive(Debug, Default, Clone, PartialEq)]
pub(super) struct Voce {
    pub chiave: String,
    pub nome: String,
    pub nota: String,
    pub gruppi: Vec<String>,
    pub logo: Option<String>,
    pub guida_id: Option<String>,
    pub indirizzo: String,
    pub agente: Option<String>,
    pub provenienza: Option<String>,
}

pub(super) fn leggi(testo: &str) -> Lista {
    let mut lista = Lista::default();
    let mut chiavi = HashSet::new();
    let mut voce: Option<Voce> = None;
    let mut protetto = false;
    for riga in testo.trim_start_matches('\u{feff}').lines().map(str::trim) {
        if let Some(resto) = riga.strip_prefix("#EXTM3U") {
            lista.guida = ["x-tvg-url", "url-tvg"]
                .iter()
                .find_map(|n| attributo(resto, n))
                .and_then(|g| g.split(',').next().map(|g| g.trim().to_owned()));
        } else if let Some(resto) = riga.strip_prefix("#EXTINF:") {
            voce = Some(da_extinf(resto));
            protetto = false;
        } else if let Some(v) = voce.as_mut() {
            if let Some(gruppo) = riga.strip_prefix("#EXTGRP:") {
                if v.gruppi.is_empty() {
                    v.gruppi = gruppi(gruppo);
                }
            } else if let Some(opzione) = riga.strip_prefix("#EXTVLCOPT:") {
                match opzione.split_once('=') {
                    Some(("http-user-agent", x)) => v.agente = pieno(x),
                    Some(("http-referrer", x)) => v.provenienza = pieno(x),
                    _ => {}
                }
            } else if riga.starts_with("#KODIPROP:") {
                protetto |= riga.contains("license_type") || riga.contains("drm");
            } else if !riga.is_empty() && !riga.starts_with('#') {
                let mut v = voce.take().expect("appena controllata");
                indirizzo(&mut v, riga);
                // I canali protetti si aprono solo nell'app di chi li trasmette.
                if protetto || !PROTOCOLLI.iter().any(|p| v.indirizzo.starts_with(p)) {
                    continue;
                }
                let base = v.guida_id.as_ref().unwrap_or(&v.nome).to_lowercase();
                v.chiave = (1..)
                    .map(|n| match n {
                        1 => base.clone(),
                        _ => format!("{base}#{n}"),
                    })
                    .find(|k| !chiavi.contains(k))
                    .expect("prima o poi è libera");
                chiavi.insert(v.chiave.clone());
                lista.canali.push(v);
            }
        }
    }
    lista
}

/// L'inverso di [`leggi`].
pub(super) fn scrivi(guida: Option<&str>, canali: &[Voce]) -> String {
    // Virgolette e ritorni a capo romperebbero la riga.
    let pulito = |t: &str| t.replace(['"', '\r', '\n'], "");
    let mut testo = String::from("#EXTM3U");
    if let Some(guida) = guida {
        testo += &format!(" x-tvg-url=\"{}\"", pulito(guida));
    }
    testo.push('\n');
    for c in canali {
        testo += "#EXTINF:-1";
        for (nome, valore) in [("tvg-id", &c.guida_id), ("tvg-logo", &c.logo)] {
            if let Some(valore) = valore {
                testo += &format!(" {nome}=\"{}\"", pulito(valore));
            }
        }
        testo += &format!(
            " group-title=\"{}\",{}",
            pulito(&c.gruppi.join(";")),
            c.nome
        );
        for nota in c.nota.split(" · ").filter(|n| !n.is_empty()) {
            testo += &match nota {
                "solo in alcuni paesi" => " [Geo-blocked]".to_owned(),
                "non sempre attivo" => " [Not 24/7]".to_owned(),
                qualita => format!(" ({qualita})"),
            };
        }
        testo.push('\n');
        for (opzione, valore) in [
            ("http-user-agent", &c.agente),
            ("http-referrer", &c.provenienza),
        ] {
            if let Some(valore) = valore {
                testo += &format!("#EXTVLCOPT:{opzione}={valore}\n");
            }
        }
        testo += &c.indirizzo;
        testo.push('\n');
    }
    testo
}

/// Un canale inserito a mano, con le stesse regole di quelli di una lista.
pub(super) fn singola(nome: &str, url: &str, gruppo: &str) -> Option<Voce> {
    let url = url.trim();
    let valido = PROTOCOLLI
        .iter()
        .any(|p| url.strip_prefix(p).is_some_and(|r| !r.is_empty()));
    valido.then_some(Voce {
        nome: pieno(nome)?,
        indirizzo: url.to_owned(),
        gruppi: gruppi(gruppo),
        ..Voce::default()
    })
}

fn da_extinf(resto: &str) -> Voce {
    // Il nome segue l'ultimo attributo. Alcune liste hanno righe malformate, con
    // virgolette e virgole spaiate prima: per questo si parte dalla fine.
    let taglio = resto.rfind("\",").map(|i| i + 1).or_else(|| {
        let mut virgolette = false;
        resto.find(|c| {
            virgolette ^= c == '"';
            c == ',' && !virgolette
        })
    });
    let (attributi, nome) = match taglio {
        Some(i) => (&resto[..i], resto[i + 1..].trim()),
        None => (resto, ""),
    };
    let nome = pieno(nome)
        .or_else(|| attributo(attributi, "tvg-name"))
        .unwrap_or_else(|| "Senza nome".into());
    let (nome, nota) = separa_nota(&nome);
    let primo = |nomi: &[&str]| nomi.iter().find_map(|n| attributo(attributi, n));
    Voce {
        nome,
        nota,
        gruppi: attributo(attributi, "group-title")
            .map(|g| gruppi(&g))
            .unwrap_or_default(),
        logo: attributo(attributi, "tvg-logo").filter(|l| l.starts_with("http")),
        guida_id: attributo(attributi, "tvg-id"),
        agente: primo(&["http-user-agent", "user-agent"]),
        provenienza: primo(&["http-referrer", "referrer"]),
        ..Voce::default()
    }
}

/// Toglie dal nome qualità e avvisi: `Rai 1 (1080p) [Geo-blocked]`.
fn separa_nota(nome: &str) -> (String, String) {
    static NOTE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"(?i)\s*(?:\((\d{3,4}[pi])\)|\[(geo-blocked|not 24/7)\])").expect("valida")
    });
    let note: Vec<_> = NOTE
        .captures_iter(nome)
        .map(|c| match c.get(1).or(c.get(2)).map(|m| m.as_str()) {
            Some(x) if x.eq_ignore_ascii_case("geo-blocked") => "solo in alcuni paesi".into(),
            Some(x) if x.eq_ignore_ascii_case("not 24/7") => "non sempre attivo".into(),
            x => x.unwrap_or_default().to_lowercase(),
        })
        .collect();
    let pulito = NOTE.replace_all(nome, "").trim().to_owned();
    if pulito.is_empty() {
        (nome.to_owned(), String::new())
    } else {
        (pulito, note.join(" · "))
    }
}

pub(super) fn gruppi(testo: &str) -> Vec<String> {
    testo
        .split(';')
        .map(str::trim)
        .filter(|g| !g.is_empty() && !g.eq_ignore_ascii_case("undefined"))
        .map(str::to_owned)
        .collect()
}

/// Alcune liste aggiungono le intestazioni in coda: `url|User-Agent=x&Referer=y`.
fn indirizzo(v: &mut Voce, riga: &str) {
    let (url, coda) = riga.split_once('|').unwrap_or((riga, ""));
    v.indirizzo = url.trim().to_owned();
    for (nome, valore) in coda.split('&').filter_map(|p| p.split_once('=')) {
        match nome.to_ascii_lowercase().as_str() {
            "user-agent" => v.agente = pieno(valore),
            "referer" | "referrer" => v.provenienza = pieno(valore),
            _ => {}
        }
    }
}

fn attributo(testo: &str, nome: &str) -> Option<String> {
    static ATTRIBUTI: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r#"([\w-]+)=(?:"([^"]*)"|([^\s",]+))"#).expect("valida"));
    ATTRIBUTI
        .captures_iter(testo)
        .find(|c| c[1].eq_ignore_ascii_case(nome))
        .and_then(|c| pieno(c.get(2).or(c.get(3))?.as_str()))
}

fn pieno(testo: &str) -> Option<String> {
    Some(testo.trim())
        .filter(|t| !t.is_empty())
        .map(str::to_owned)
}

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn legge_attributi_note_e_opzioni() {
        let l = leggi(concat!(
            "\u{feff}#EXTM3U x-tvg-url=\"https://g.it/a.xml.gz,https://g.it/b.xml\"\r\n",
            "#EXTINF:-1 tvg-id=\"Uno.it@SD\" tvg-logo=\"https://l.it/1.png\" ",
            "group-title=\"News;Undefined;Kids\",Uno, due (1080p) [Geo-blocked]\r\n",
            "#EXTVLCOPT:http-user-agent=Prova/1\r\n\r\n",
            "https://v.it/1.m3u8\r\n",
            "#EXTINF:-1 tvg-name=\"A, B\" tvg-logo=\"\",\n#EXTGRP:Sport\nhttp://v.it/2|Referer=https://v.it/\n",
        ));
        assert_eq!(l.guida.as_deref(), Some("https://g.it/a.xml.gz"));
        assert_eq!(
            l.canali[0],
            Voce {
                chiave: "uno.it@sd".into(),
                nome: "Uno, due".into(),
                nota: "1080p · solo in alcuni paesi".into(),
                gruppi: vec!["News".into(), "Kids".into()],
                logo: Some("https://l.it/1.png".into()),
                guida_id: Some("Uno.it@SD".into()),
                indirizzo: "https://v.it/1.m3u8".into(),
                agente: Some("Prova/1".into()),
                provenienza: None,
            }
        );
        let b = &l.canali[1];
        assert_eq!(
            (b.nome.as_str(), b.indirizzo.as_str()),
            ("A, B", "http://v.it/2")
        );
        assert_eq!(b.gruppi, ["Sport"]);
        assert_eq!(b.provenienza.as_deref(), Some("https://v.it/"));
        assert_eq!(b.logo, None);
    }

    #[test]
    fn intestazioni_nella_riga_del_canale() {
        let l = leggi(
            "#EXTM3U\n#EXTINF:-1 http-referrer=\"https://v.it/\" \
             http-user-agent=\"Mozilla/5.0 (KHTML, like Gecko)\" group-title=\"News\",Rai\n\
             https://v.it/1",
        );
        let c = &l.canali[0];
        assert_eq!(
            (c.nome.as_str(), &c.gruppi[..]),
            ("Rai", &["News".to_owned()][..])
        );
        assert_eq!(c.agente.as_deref(), Some("Mozilla/5.0 (KHTML, like Gecko)"));
        assert_eq!(c.provenienza.as_deref(), Some("https://v.it/"));
    }

    #[test]
    fn riga_malformata() {
        let l = leggi(
            "#EXTINF:-1 tvg-id=\"r2\" group-title=\"News\",like Gecko) Chrome/149\" \
             group-title=\"News\",Rai 2, HD (1080p)\nhttps://v.it/2",
        );
        let c = &l.canali[0];
        assert_eq!((c.nome.as_str(), c.nota.as_str()), ("Rai 2, HD", "1080p"));
        assert_eq!(c.guida_id.as_deref(), Some("r2"));
    }

    #[test]
    fn scarta_file_locali_e_canali_protetti() {
        let l = leggi(
            "#EXTM3U\n#EXTINF:-1,A\nfile:///etc/passwd\n#EXTINF:-1,B\n/etc/passwd\n\
             #EXTINF:-1,C\n#KODIPROP:inputstream.adaptive.license_type=com.widevine.alpha\nhttps://v.it/c.mpd\n\
             #EXTINF:-1,D\nhttps://v.it/d\n#EXTINF:-1,D\nhttps://v.it/d2",
        );
        let chiavi: Vec<_> = l.canali.iter().map(|c| c.chiave.as_str()).collect();
        assert_eq!(chiavi, ["d", "d#2"]);
    }

    #[test]
    fn un_flusso_singolo_non_e_una_lista() {
        let hls = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg1.ts\n#EXTINF:6.0,\nseg2.ts";
        assert!(leggi(hls).canali.is_empty());
    }
}

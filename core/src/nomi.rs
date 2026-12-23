//! Ricava titolo, anno ed episodio dal nome di un file video.

use std::{path::Path, sync::LazyLock};

use regex::Regex;

use crate::Tipo;

const ESTENSIONI: &[&str] = &[
    "mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "mpg", "mpeg", "wmv", "flv", "ogv",
];

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct NomeLetto {
    pub tipo: Tipo,
    pub nome: String,
    pub anno: Option<i64>,
    pub stagione: Option<i64>,
    pub episodio: Option<i64>,
    pub episodio_fine: Option<i64>,
}

macro_rules! regex {
    ($nome:ident, $modello:literal) => {
        static $nome: LazyLock<Regex> =
            LazyLock::new(|| Regex::new($modello).expect("espressione valida"));
    };
}

regex!(GRUPPO, r"^\s*\[[^\]]*\]\s*");
regex!(
    EPISODIO,
    r"(?i)\bs(\d{1,2})\s?e(\d{1,4})(?:\s?-?\s?e(\d{1,4}))?\b"
);
regex!(EPISODIO_X, r"(?i)\b(\d{1,2})x(\d{2,3})\b");
regex!(
    EPISODIO_ANIME,
    r"^(.+?)\s-\s(\d{1,4})(?:v\d)?(?:\s|\[|\(|$)"
);
regex!(ANNO, r"\b((?:19|20)\d{2})\b");
regex!(
    QUALITA,
    r"(?i)\b(2160p|1080[pi]|720p|576p|480p|4k|uhd|blu-?ray|bdrip|brrip|bdremux|remux|web-?dl|web-?rip|web|hdtv|hdr|hdr10|dvdrip|x26[45]|h\s?26[45]|hevc|xvid|divx|ita|eng|multi|proper|repack|extended|unrated)\b"
);
regex!(
    CARTELLA_STAGIONE,
    r"(?i)^(?:season|stagione|serie|s)\s*(\d{1,2})$|^speciali?s?$"
);
regex!(EXTRA, r"(?i)(?:^|[\s\-])(?:sample|trailer|featurette)$");

pub(crate) fn e_un_video(percorso: &Path) -> bool {
    let estensione = percorso
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| ESTENSIONI.contains(&e.to_ascii_lowercase().as_str()));
    // I file "._" sono metadati lasciati da macOS.
    estensione
        && percorso
            .file_stem()
            .and_then(|n| n.to_str())
            .is_some_and(|n| !n.starts_with("._") && !EXTRA.is_match(&spazi(n)))
}

pub(crate) fn leggi(percorso: &Path) -> NomeLetto {
    let grezzo = spazi(&percorso.file_stem().unwrap_or_default().to_string_lossy());
    let testo = GRUPPO.replace(&grezzo, "").into_owned();
    let con_gruppo = testo.len() != grezzo.len();
    let numero = |t: &str| t.parse::<i64>().ok();

    let serie = |prima: &str, stagione, episodio, episodio_fine| {
        let (mut nome, mut anno) = titolo_e_anno(prima);
        if nome.is_empty() {
            (nome, anno) = dalla_cartella(percorso);
        }
        NomeLetto {
            tipo: Tipo::Serie,
            nome,
            anno,
            stagione,
            episodio,
            episodio_fine,
        }
    };
    if let Some(c) = EPISODIO.captures(&testo) {
        let inizio = c.get(0).expect("gruppo intero").start();
        let fine = c.get(3).and_then(|f| numero(f.as_str()));
        return serie(&testo[..inizio], numero(&c[1]), numero(&c[2]), fine);
    }
    if let Some(c) = EPISODIO_X.captures(&testo) {
        let inizio = c.get(0).expect("gruppo intero").start();
        return serie(&testo[..inizio], numero(&c[1]), numero(&c[2]), None);
    }
    if con_gruppo && let Some(c) = EPISODIO_ANIME.captures(&testo) {
        return serie(&c[1], Some(1), numero(&c[2]), None);
    }
    let (nome, anno) = titolo_e_anno(&testo);
    NomeLetto {
        tipo: Tipo::Film,
        nome: if nome.is_empty() {
            testo.trim().to_owned()
        } else {
            nome
        },
        anno,
        stagione: None,
        episodio: None,
        episodio_fine: None,
    }
}

/// Forma usata per confrontare due titoli: solo lettere e cifre, senza accenti.
pub(crate) fn confrontabile(titolo: &str) -> String {
    titolo
        .to_lowercase()
        .chars()
        .filter(|c| c.is_alphanumeric())
        .map(|c| match c {
            'à' | 'á' | 'â' | 'ä' | 'ã' | 'å' => 'a',
            'è' | 'é' | 'ê' | 'ë' => 'e',
            'ì' | 'í' | 'î' | 'ï' => 'i',
            'ò' | 'ó' | 'ô' | 'ö' | 'õ' => 'o',
            'ù' | 'ú' | 'û' | 'ü' => 'u',
            'ç' => 'c',
            'ñ' => 'n',
            c => c,
        })
        .collect()
}

fn spazi(nome: &str) -> String {
    nome.replace(['.', '_'], " ")
}

fn titolo_e_anno(testo: &str) -> (String, Option<i64>) {
    let fine = QUALITA
        .find_iter(testo)
        .map(|m| m.start())
        .find(|i| !testo[..*i].trim().is_empty())
        .unwrap_or(testo.len());
    let testo = &testo[..fine];
    // L'anno è l'ultimo numero plausibile che non apre il titolo ("2001 ... 1968").
    let anno = ANNO
        .find_iter(testo)
        .filter(|m| !pulito(&testo[..m.start()]).is_empty())
        .filter_map(|m| Some((m.start(), m.as_str().parse::<i64>().ok()?)))
        .filter(|(_, a)| (1900..=2035).contains(a))
        .last();
    match anno {
        Some((i, a)) => (pulito(&testo[..i]), Some(a)),
        None => (pulito(testo), None),
    }
}

fn pulito(testo: &str) -> String {
    testo
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .trim_matches([' ', '-', '(', '[', ')', ']', ','])
        .to_owned()
}

/// Per file come `Serie/Stagione 1/S01E02.mkv`.
fn dalla_cartella(percorso: &Path) -> (String, Option<i64>) {
    percorso
        .ancestors()
        .skip(1)
        .filter_map(|c| c.file_name()?.to_str())
        .map(spazi)
        .find(|n| !CARTELLA_STAGIONE.is_match(n.trim()))
        .map(|n| titolo_e_anno(&n))
        .unwrap_or_default()
}

#[cfg(test)]
mod prove {
    use super::*;

    #[track_caller]
    fn film(file: &str, nome: &str, anno: Option<i64>) {
        let l = leggi(Path::new(file));
        assert_eq!((l.tipo, l.nome.as_str(), l.anno), (Tipo::Film, nome, anno));
    }

    #[track_caller]
    fn serie(file: &str, nome: &str, stagione: i64, episodio: i64) {
        let l = leggi(Path::new(file));
        assert_eq!(l.tipo, Tipo::Serie);
        assert_eq!(l.nome, nome);
        assert_eq!((l.stagione, l.episodio), (Some(stagione), Some(episodio)));
    }

    #[test]
    fn legge_i_film() {
        film("Dune.2021.2160p.WEB-DL.x265.mkv", "Dune", Some(2021));
        film(
            "La città incantata (2001).mkv",
            "La città incantata",
            Some(2001),
        );
        film(
            "2001 A Space Odyssey 1968 1080p.mkv",
            "2001 A Space Odyssey",
            Some(1968),
        );
        film(
            "Blade.Runner.2049.2017.mkv",
            "Blade Runner 2049",
            Some(2017),
        );
        film("Blade Runner 2049 1080p.mkv", "Blade Runner 2049", None);
        film("1917.mkv", "1917", None);
        film("Vacanze al mare.mp4", "Vacanze al mare", None);
    }

    #[test]
    fn legge_gli_episodi() {
        serie("Game.of.Thrones.S01E02.720p.mkv", "Game of Thrones", 1, 2);
        serie("Il Trono di Spade 3x09.avi", "Il Trono di Spade", 3, 9);
        serie(
            "[Gruppo] Cowboy Bebop - 05 [1080p].mkv",
            "Cowboy Bebop",
            1,
            5,
        );
        serie("Dark/Stagione 2/S02E04.mkv", "Dark", 2, 4);
        serie("Doctor Who (2005)/S01/S01E01.mkv", "Doctor Who", 1, 1);
        let doppio = leggi(Path::new("Lost.S01E01E02.mkv"));
        assert_eq!((doppio.episodio, doppio.episodio_fine), (Some(1), Some(2)));
        // La risoluzione non è un episodio.
        film("Alien 1920x1080.mkv", "Alien 1920x1080", None);
    }

    #[test]
    fn riconosce_i_video() {
        assert!(e_un_video(Path::new("a/Film.MKV")));
        for no in [
            "a.srt",
            "film-sample.mkv",
            "Film-trailer.mp4",
            "._Film.mkv",
            "mkv",
        ] {
            assert!(!e_un_video(Path::new(no)), "{no}");
        }
    }
}

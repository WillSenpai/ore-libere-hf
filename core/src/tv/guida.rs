//! Lettura della guida TV in formato XMLTV.

use std::collections::HashMap;

use quick_xml::{Reader, XmlVersion, events::Event};

#[derive(Debug, Clone, PartialEq)]
pub(super) struct Trasmissione {
    pub inizio: i64,
    pub fine: i64,
    pub titolo: String,
    pub descrizione: String,
}

/// Associa i canali della guida a quelli della lista: per identificativo,
/// con o senza la variante dopo `@`, altrimenti per nome.
pub(super) struct Abbinamento(HashMap<String, Vec<i64>>);

impl Abbinamento {
    pub fn nuovo<'a>(canali: impl Iterator<Item = (i64, Option<&'a str>, &'a str)>) -> Self {
        let mut mappa: HashMap<String, Vec<i64>> = HashMap::new();
        let mut aggiungi = |chiave: String, id| {
            let voci = mappa.entry(chiave).or_default();
            if !voci.contains(&id) {
                voci.push(id);
            }
        };
        for (id, guida, nome) in canali {
            if let Some(g) = guida {
                aggiungi(format!("id:{}", g.to_lowercase()), id);
                if let Some((base, _)) = g.split_once('@') {
                    aggiungi(format!("id:{}", base.to_lowercase()), id);
                }
            }
            aggiungi(format!("nome:{}", semplice(nome)), id);
        }
        Self(mappa)
    }

    fn per_id(&self, id: &str) -> &[i64] {
        self.cerca(format!("id:{}", id.to_lowercase()))
    }

    fn per_nome(&self, nome: &str) -> &[i64] {
        self.cerca(format!("nome:{}", semplice(nome)))
    }

    fn cerca(&self, chiave: String) -> &[i64] {
        self.0.get(&chiave).map_or(&[], Vec::as_slice)
    }
}

/// `Rai 1 HD` e `RAI1` sono lo stesso canale.
fn semplice(nome: &str) -> String {
    let nome = nome.to_lowercase();
    nome.split(|c: char| !c.is_alphanumeric())
        .filter(|p| !matches!(*p, "hd" | "sd" | "fhd" | "uhd" | "4k" | "italy"))
        .collect()
}

/// Trasmissioni dei soli canali noti che cadono tra `da` e `a`.
pub(super) fn leggi(
    xml: &str,
    canali: &Abbinamento,
    (da, a): (i64, i64),
) -> Result<HashMap<i64, Vec<Trasmissione>>, quick_xml::Error> {
    let mut lettore = Reader::from_str(xml);
    let mut trovati: HashMap<i64, Vec<Trasmissione>> = HashMap::new();
    // Canale della guida → canali della lista.
    let mut noti: HashMap<String, Vec<i64>> = HashMap::new();
    let mut canale = String::new();
    let mut programma: Option<(String, Trasmissione)> = None;
    let mut testo = String::new();
    loop {
        match lettore.read_event()? {
            Event::Start(e) => {
                testo.clear();
                let attributo = |nome: &str| -> Option<String> {
                    let a = e.try_get_attribute(nome).ok()??;
                    let valore = a.normalized_value(XmlVersion::Implicit1_0).ok()?;
                    Some(valore.into_owned())
                };
                match e.name().as_ref() {
                    "channel" => canale = attributo("id").unwrap_or_default(),
                    "programme" => {
                        let inizio = attributo("start").and_then(|t| istante(&t));
                        programma = inizio.zip(attributo("channel")).map(|(inizio, c)| {
                            let fine = attributo("stop").and_then(|t| istante(&t));
                            let t = Trasmissione {
                                inizio,
                                // Zero se manca: vale l'inizio della successiva.
                                fine: fine.unwrap_or(0),
                                titolo: String::new(),
                                descrizione: String::new(),
                            };
                            (c, t)
                        });
                    }
                    _ => {}
                }
            }
            Event::Text(t) => testo.push_str(&t),
            Event::CData(t) => testo.push_str(&t),
            Event::GeneralRef(r) => {
                if let Ok(Some(c)) = r.resolve_char_ref() {
                    testo.push(c);
                } else if let Some(s) = quick_xml::escape::resolve_predefined_entity(&r) {
                    testo.push_str(s);
                }
            }
            Event::End(e) => {
                let contenuto = testo.split_whitespace().collect::<Vec<_>>().join(" ");
                match (e.name().as_ref(), &mut programma) {
                    ("display-name", _) => {
                        let voci = noti.entry(canale.clone()).or_default();
                        for id in canali.per_nome(&contenuto) {
                            if !voci.contains(id) {
                                voci.push(*id);
                            }
                        }
                    }
                    // La prima lingua è quella del canale.
                    ("title", Some((_, p))) if p.titolo.is_empty() => p.titolo = contenuto,
                    ("desc", Some((_, p))) if p.descrizione.is_empty() => {
                        p.descrizione = contenuto;
                    }
                    ("programme", Some(_)) => {
                        let (c, p) = programma.take().expect("appena controllato");
                        let utile = p.inizio < a && (p.fine == 0 || p.fine > da);
                        if utile && !p.titolo.is_empty() {
                            let per_id = canali.per_id(&c);
                            let ids = if per_id.is_empty() {
                                noti.get(&c).map_or(&[][..], Vec::as_slice)
                            } else {
                                per_id
                            };
                            for id in ids {
                                trovati.entry(*id).or_default().push(p.clone());
                            }
                        }
                    }
                    _ => {}
                }
                testo.clear();
            }
            Event::Eof => break,
            _ => {}
        }
    }
    for elenco in trovati.values_mut() {
        elenco.sort_by_key(|t| t.inizio);
        elenco.dedup_by_key(|t| t.inizio);
        for i in 0..elenco.len() {
            if elenco[i].fine <= elenco[i].inizio {
                elenco[i].fine = elenco.get(i + 1).map_or(0, |t| t.inizio);
            }
        }
        elenco.retain(|t| t.fine > t.inizio.max(da));
    }
    trovati.retain(|_, elenco| !elenco.is_empty());
    Ok(trovati)
}

/// `20261223143000 +0100` in secondi dal 1970. Senza fuso vale UTC.
fn istante(testo: &str) -> Option<i64> {
    let testo = testo.trim();
    let cifre = testo.bytes().take_while(u8::is_ascii_digit).count();
    let (data, fuso) = testo.split_at(cifre);
    let n = |da: usize, a: usize| data.get(da..a)?.parse::<i64>().ok();
    let (anno, mese, giorno) = (n(0, 4)?, n(4, 6)?, n(6, 8)?);
    if !(1..=12).contains(&mese) || !(1..=31).contains(&giorno) {
        return None;
    }
    let ora = n(8, 10).unwrap_or(0) * 3600 + n(10, 12).unwrap_or(0) * 60 + n(12, 14).unwrap_or(0);
    // Giorni dal 1970 nel calendario gregoriano, con l'anno che parte da marzo.
    let a = if mese <= 2 { anno - 1 } else { anno };
    let era = a.div_euclid(400);
    let anno_era = a.rem_euclid(400);
    let giorno_anno = (153 * ((mese + 9) % 12) + 2) / 5 + giorno - 1;
    let giorni =
        era * 146_097 + anno_era * 365 + anno_era / 4 - anno_era / 100 + giorno_anno - 719_468;
    let fuso = fuso.trim();
    let scarto = match fuso.as_bytes().first() {
        Some(segno @ (b'+' | b'-')) => {
            let cifre = fuso[1..].replace(':', "");
            let ore: i64 = cifre.get(..2)?.parse().ok()?;
            let minuti: i64 = cifre.get(2..4).unwrap_or("0").parse().ok()?;
            (ore * 3600 + minuti * 60) * if *segno == b'-' { -1 } else { 1 }
        }
        _ => 0,
    };
    Some(giorni * 86_400 + ora - scarto)
}

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn istanti() {
        assert_eq!(istante("19700101000000 +0000"), Some(0));
        assert_eq!(istante("20260920122640 +0000"), Some(1_789_907_200));
        assert_eq!(istante("20260920142640 +0200"), Some(1_789_907_200));
        assert_eq!(istante("20240229000000"), Some(1_709_164_800));
        assert_eq!(istante("202609201226 -01:00"), Some(1_789_910_760));
        assert_eq!(istante("oggi"), None);
    }

    #[test]
    fn abbina_e_completa_gli_orari() {
        let canali = [
            (1, Some("Uno.it@SD"), "Uno"),
            (2, Some("altro"), "Rai 2 HD"),
            (3, None, "Assente"),
        ];
        let a = Abbinamento::nuovo(canali.into_iter());
        let xml = r#"<?xml version="1.0"?><!DOCTYPE tv SYSTEM "xmltv.dtd"><tv>
          <channel id="uno.it"><display-name>Primo</display-name></channel>
          <channel id="r2"><display-name lang="it">RAI 2</display-name></channel>
          <programme start="19700101000100 +0000" channel="uno.it">
            <title>A &amp; B &#232;</title><title lang="en">No</title><desc><![CDATA[x < y]]></desc></programme>
          <programme start="19700101000200 +0000" stop="19700101000300 +0000" channel="uno.it"><title>C</title></programme>
          <programme start="19700101000000 +0000" stop="19700101000030 +0000" channel="r2"><title>Finito</title></programme>
          <programme start="19700101000100 +0000" stop="19700101000300 +0000" channel="r2"><title>D</title></programme>
          <programme start="19700101000100 +0000" stop="19700101000300 +0000" channel="boh"><title>E</title></programme>
        </tv>"#;
        let g = leggi(xml, &a, (60, 1000)).unwrap();
        assert_eq!(g.len(), 2);
        assert_eq!(
            g[&1][0],
            Trasmissione {
                inizio: 60,
                fine: 120,
                titolo: "A & B è".into(),
                descrizione: "x < y".into()
            }
        );
        assert_eq!(g[&1][1].titolo, "C");
        assert_eq!(g[&2].iter().map(|t| &t.titolo).collect::<Vec<_>>(), ["D"]);
    }
}

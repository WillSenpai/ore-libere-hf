//! Prova del catalogo da terminale.

use std::{env, process::ExitCode};

use studio_core::{Catalogo, Immagine, Tipo, Titolo, Tmdb, url_immagine};

const USO: &str = "uso:
  catalogo home              righe della Home, aggiornando quelle scadute
  catalogo cerca <testo>     ricerca su TMDB
  catalogo locale <testo>    ricerca senza rete
  catalogo film|serie <id>   scheda completa

ambiente: TMDB_TOKEN (obbligatorio), STUDIO_DB (predefinito catalogo.db),
          STUDIO_LINGUA (predefinita it-IT)";

#[tokio::main]
async fn main() -> ExitCode {
    match esegui().await {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{e}");
            ExitCode::FAILURE
        }
    }
}

async fn esegui() -> Result<(), Box<dyn std::error::Error>> {
    let argomenti: Vec<String> = env::args().skip(1).collect();
    let comando = argomenti.first().ok_or(USO)?.as_str();
    let resto = argomenti[1..].join(" ");
    let variabile = |nome, predefinita: &str| env::var(nome).unwrap_or_else(|_| predefinita.into());

    let tmdb = Tmdb::nuovo(
        &variabile("TMDB_TOKEN", ""),
        &variabile("STUDIO_LINGUA", "it-IT"),
    )?;
    let catalogo = Catalogo::apri(variabile("STUDIO_DB", "catalogo.db"), tmdb)?;
    match (comando, resto.as_str()) {
        ("home", "") => {
            for riga in catalogo.aggiorna_home(false).await? {
                if let Err(e) = riga.esito {
                    eprintln!("{}: {e}", riga.nome);
                }
            }
            for riga in catalogo.home()? {
                println!("\n{} ({})", riga.nome, riga.titoli.len());
                stampa(&riga.titoli[..riga.titoli.len().min(6)]);
            }
        }
        ("cerca", testo) if !testo.is_empty() => stampa(&catalogo.cerca(testo).await?),
        ("locale", testo) if !testo.is_empty() => stampa(&catalogo.cerca_locale(testo)?),
        ("film" | "serie", id) => {
            let tipo = if comando == "film" {
                Tipo::Film
            } else {
                Tipo::Serie
            };
            let d = catalogo
                .dettaglio(tipo, id.parse().map_err(|_| USO)?)
                .await?;
            stampa(std::slice::from_ref(&d.titolo));
            if let Some(slogan) = &d.slogan {
                println!("  «{slogan}»");
            }
            println!("  {}", d.titolo.trama);
            println!("  Generi: {}", d.generi.join(", "));
            if let Some(m) = d.durata_minuti {
                println!("  Durata: {m} min");
            }
            println!("  Di: {}", d.autori.join(", "));
            for i in d.cast.iter().take(5) {
                println!("  - {} ({})", i.nome, i.personaggio);
            }
            for s in &d.stagioni {
                println!("  {}: {} episodi", s.nome, s.episodi);
            }
            println!("  IMDb: {}", d.imdb_id.as_deref().unwrap_or("-"));
            if let Some(t) = &d.trailer {
                println!("  Trailer: https://youtu.be/{t}");
            }
            if let Some(p) = &d.titolo.poster {
                println!("  Poster: {}", url_immagine(p, Immagine::Poster));
            }
        }
        _ => return Err(USO.into()),
    }
    Ok(())
}

fn stampa(titoli: &[Titolo]) {
    for t in titoli {
        let tipo = if t.tipo == Tipo::Film {
            "film "
        } else {
            "serie"
        };
        let anno = t.anno.map_or("----".into(), |a| a.to_string());
        println!(
            "  {tipo} {:>8}  {anno}  {:>4.1}  {}",
            t.tmdb_id, t.voto, t.titolo
        );
    }
}

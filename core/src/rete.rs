//! Come si creano i client HTTP di tutto il core.

use reqwest::ClientBuilder;

/// Su Windows valgono i certificati del sistema. Su Android leggerli
/// richiederebbe codice Java: si usano quelli di Mozilla, compresi qui.
pub(crate) fn client() -> ClientBuilder {
    let client = reqwest::Client::builder();
    #[cfg(target_os = "android")]
    let client = client.tls_certs_only(
        webpki_root_certs::TLS_SERVER_ROOT_CERTS
            .iter()
            .filter_map(|c| reqwest::Certificate::from_der(c).ok()),
    );
    client
}

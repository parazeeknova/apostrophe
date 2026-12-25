use std::fs;
use std::path::Path;
use std::process::Command;

use apos::command::run_cmd;
use apos::state_file::atomic_write;
use serde::Deserialize;

const DESKTOP_NIX: &str = "modules/hosts/apostrophe/packages/desktop.nix";
const BLOCK_MARKER: &str = "cap = pkgs.stdenv.mkDerivation";
const BLOCK_END_MARKER: &str = "\n      });";
const RELEASES_API: &str = "https://api.github.com/repos/CapSoftware/Cap/releases/latest";

#[derive(Debug, Deserialize)]
struct GitHubRelease {
    tag_name: String,
    body: String,
}

#[derive(Debug, Deserialize)]
struct DownloadsJson {
    #[serde(rename = "linux-deb")]
    linux_deb: String,
}

#[derive(Deserialize)]
struct PrefetchResult {
    hash: String,
}

#[derive(Debug, PartialEq, Eq)]
struct CapRelease {
    version: String,
    deb_url: String,
}

fn version_parts(version: &str) -> Option<[u32; 3]> {
    let mut parts = version.split('.');
    let parse = |part: &str| {
        if part.is_empty() || !part.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        part.parse().ok()
    };
    let major = parse(parts.next()?)?;
    let minor = parse(parts.next()?)?;
    let patch = parse(parts.next()?)?;
    if parts.next().is_some() {
        return None;
    }
    Some([major, minor, patch])
}

fn parse_release(json: &str) -> Option<CapRelease> {
    let release: GitHubRelease = serde_json::from_str(json).ok()?;
    let version = release.tag_name.strip_prefix("cap-v")?;
    version_parts(version)?;
    let start = release.body.find("<!-- DOWNLOADS_JSON ")? + "<!-- DOWNLOADS_JSON ".len();
    let end = release.body[start..].find(" -->")?;
    let downloads: DownloadsJson =
        serde_json::from_str(release.body[start..start + end].trim()).ok()?;
    if !downloads
        .linux_deb
        .starts_with("https://cdn.crabnebula.app/asset/")
    {
        return None;
    }
    Some(CapRelease {
        version: version.to_owned(),
        deb_url: downloads.linux_deb,
    })
}

fn fetch_latest_release() -> Option<CapRelease> {
    let body = run_cmd(
        "curl",
        &[
            "--fail",
            "--silent",
            "--location",
            "--retry",
            "2",
            "--connect-timeout",
            "10",
            "--max-time",
            "25",
            RELEASES_API,
        ],
    )?;
    parse_release(&body)
}

fn prefetch_hash(url: &str) -> Result<String, Box<dyn std::error::Error>> {
    let output = Command::new("nix")
        .args([
            "store",
            "prefetch-file",
            "--option",
            "connect-timeout",
            "30",
            "--json",
            url,
        ])
        .output()?;
    if !output.status.success() {
        return Err(format!(
            "Could not prefetch {url}: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        )
        .into());
    }
    let PrefetchResult { hash } = serde_json::from_slice(&output.stdout)?;
    if !hash.starts_with("sha256-") {
        return Err(format!("Unexpected SRI hash output: {hash}").into());
    }
    Ok(hash)
}

fn find_block_range(content: &str, marker: &str) -> Option<(usize, usize)> {
    let start = content.find(marker)?;
    let end_rel = content[start..].find(BLOCK_END_MARKER)?;
    Some((start, start + end_rel + BLOCK_END_MARKER.len()))
}

fn extract_field(block: &str, prefix: &str, suffix: &str) -> Option<String> {
    let start = block.find(prefix)? + prefix.len();
    let end = block[start..].find(suffix)?;
    Some(block[start..start + end].to_owned())
}

struct CapPin<'a> {
    version: &'a str,
    url: &'a str,
    hash: &'a str,
}

fn replace_in_block(
    content: &str,
    marker: &str,
    current: &CapPin<'_>,
    next: &CapPin<'_>,
) -> Option<String> {
    let (start, end) = find_block_range(content, marker)?;
    let block = &content[start..end];
    let ver_from = format!("version = \"{}\";", current.version);
    let ver_to = format!("version = \"{}\";", next.version);
    let url_from = format!("url = \"{}\";", current.url);
    let url_to = format!("url = \"{}\";", next.url);
    let hash_from = format!("hash = \"{}\";", current.hash);
    let hash_to = format!("hash = \"{}\";", next.hash);
    if !block.contains(&ver_from) || !block.contains(&url_from) || !block.contains(&hash_from) {
        return None;
    }
    let updated_block = block
        .replacen(&ver_from, &ver_to, 1)
        .replacen(&url_from, &url_to, 1)
        .replacen(&hash_from, &hash_to, 1);
    Some(format!(
        "{}{}{}",
        &content[..start],
        updated_block,
        &content[end..]
    ))
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let path = Path::new(DESKTOP_NIX);
    let content = fs::read_to_string(path)?;
    let (start, end) = find_block_range(&content, BLOCK_MARKER)
        .ok_or("Could not find cap block in desktop.nix")?;
    let block = &content[start..end];
    let current_ver =
        extract_field(block, "version = \"", "\";").ok_or("Could not parse current Cap version")?;
    let current_url =
        extract_field(block, "url = \"", "\";").ok_or("Could not parse current Cap URL")?;
    let current_hash =
        extract_field(block, "hash = \"", "\";").ok_or("Could not parse current Cap hash")?;
    let current_parts = version_parts(&current_ver).ok_or("Invalid pinned Cap version")?;

    let Some(release) = fetch_latest_release() else {
        eprintln!("Could not check for Cap releases. Keeping {current_ver}.");
        return Ok(());
    };
    let latest_parts = version_parts(&release.version).ok_or("Invalid Cap release version")?;
    if latest_parts <= current_parts {
        println!("Cap {current_ver} is up to date.");
        return Ok(());
    }

    let new_hash = prefetch_hash(&release.deb_url)?;
    let current = CapPin {
        version: &current_ver,
        url: &current_url,
        hash: &current_hash,
    };
    let next = CapPin {
        version: &release.version,
        url: &release.deb_url,
        hash: &new_hash,
    };
    let updated = replace_in_block(&content, BLOCK_MARKER, &current, &next)
        .ok_or("Failed to update cap in desktop.nix")?;
    atomic_write(path, updated.as_bytes())?;
    println!("Updated Cap from {current_ver} to {}", release.version);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_JSON: &str = r#"{
  "tag_name": "cap-v0.7.1",
  "body": "notes\n<!-- DOWNLOADS_JSON {\"linux-deb\":\"https://cdn.crabnebula.app/asset/01M9R0KDZV3BN2S780S41ANCBE\",\"linux-appimage\":\"https://cdn.crabnebula.app/asset/01M9R0KMF9MWE2RKT0W6CCK4V0\"} -->\n"
}"#;

    #[test]
    fn parses_real_release_json() {
        let parsed = parse_release(SAMPLE_JSON).expect("valid release");
        assert_eq!(parsed.version, "0.7.1");
        assert_eq!(
            parsed.deb_url,
            "https://cdn.crabnebula.app/asset/01M9R0KDZV3BN2S780S41ANCBE"
        );
    }

    #[test]
    fn rejects_unexpected_host() {
        let bad = r#"{
  "tag_name": "cap-v0.7.2",
  "body": "<!-- DOWNLOADS_JSON {\"linux-deb\":\"https://evil.example/cap.deb\"} -->"
}"#;
        assert!(parse_release(bad).is_none());
    }

    #[test]
    fn replaces_only_cap_block() {
        let nix = r#"      zlibrary = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "z-library";
        version = "0.7.1";
        url = "https://cdn.crabnebula.app/asset/OLD";
        hash = "sha256-old";
      });
      cap = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = "cap";
        version = "0.7.1";
        src = pkgs.fetchurl {
          url = "https://cdn.crabnebula.app/asset/OLD";
          hash = "sha256-old";
        };
      });
"#;
        let current = CapPin {
            version: "0.7.1",
            url: "https://cdn.crabnebula.app/asset/OLD",
            hash: "sha256-old",
        };
        let next = CapPin {
            version: "0.7.2",
            url: "https://cdn.crabnebula.app/asset/NEW",
            hash: "sha256-new",
        };
        let updated = replace_in_block(nix, BLOCK_MARKER, &current, &next).expect("updated");
        assert!(updated.contains("pname = \"z-library\";\n        version = \"0.7.1\";"));
        assert!(updated.contains("pname = \"cap\";\n        version = \"0.7.2\";"));
        assert!(updated.contains("url = \"https://cdn.crabnebula.app/asset/NEW\";"));
        assert!(updated.contains("hash = \"sha256-new\";"));
    }
}

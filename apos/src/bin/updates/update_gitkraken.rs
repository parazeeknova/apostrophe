use std::fs;
use std::path::Path;
use std::process::Command;

use apos::command::run_cmd;
use apos::state_file::atomic_write;
use serde::Deserialize;

const DEV_NIX: &str = "modules/hosts/apostrophe/packages/dev.nix";
const BLOCK_MARKER: &str = "gitkraken = pkgs.gitkraken.overrideAttrs";
const BLOCK_END_MARKER: &str = "\n      });";
const RELEASES_URL: &str = "https://api.gitkraken.dev/releases/production/linux/x64/RELEASES";

#[derive(Debug, Deserialize)]
struct ReleaseManifest {
    name: String,
    url_targz: String,
}

#[derive(Deserialize)]
struct PrefetchResult {
    hash: String,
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

fn expected_targz_url(version: &str) -> String {
    format!(
        "https://api.gitkraken.dev/releases/production/linux/x64/{version}/gitkraken-amd64.tar.gz"
    )
}

fn parse_release(json: &str) -> Option<ReleaseManifest> {
    let manifest: ReleaseManifest = serde_json::from_str(json).ok()?;
    version_parts(&manifest.name)?;
    if manifest.url_targz != expected_targz_url(&manifest.name) {
        return None;
    }
    Some(manifest)
}

fn fetch_latest_release() -> Option<ReleaseManifest> {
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
            RELEASES_URL,
        ],
    )?;
    parse_release(&body)
}

fn prefetch_unpacked_hash(url: &str) -> Result<String, Box<dyn std::error::Error>> {
    let output = Command::new("nix")
        .args([
            "store",
            "prefetch-file",
            "--option",
            "http2",
            "false",
            "--option",
            "connect-timeout",
            "30",
            "--unpack",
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

fn replace_in_block(
    content: &str,
    marker: &str,
    old_version: &str,
    new_version: &str,
    old_hash: &str,
    new_hash: &str,
) -> Option<String> {
    let (start, end) = find_block_range(content, marker)?;
    let block = &content[start..end];
    let ver_from = format!("version = \"{old_version}\";");
    let ver_to = format!("version = \"{new_version}\";");
    let hash_from = format!("hash = \"{old_hash}\";");
    let hash_to = format!("hash = \"{new_hash}\";");
    if !block.contains(&ver_from) || !block.contains(&hash_from) {
        return None;
    }
    let updated_block = block
        .replacen(&ver_from, &ver_to, 1)
        .replacen(&hash_from, &hash_to, 1);
    Some(format!(
        "{}{}{}",
        &content[..start],
        updated_block,
        &content[end..]
    ))
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let path = Path::new(DEV_NIX);
    let content = fs::read_to_string(path)?;
    let (start, end) = find_block_range(&content, BLOCK_MARKER)
        .ok_or("Could not find gitkraken block in dev.nix")?;
    let block = &content[start..end];
    let current_ver = extract_field(block, "version = \"", "\";")
        .ok_or("Could not parse current GitKraken version")?;
    let current_hash =
        extract_field(block, "hash = \"", "\";").ok_or("Could not parse current GitKraken hash")?;
    let current_parts = version_parts(&current_ver).ok_or("Invalid pinned GitKraken version")?;

    let Some(release) = fetch_latest_release() else {
        eprintln!("Could not check for GitKraken releases. Keeping {current_ver}.");
        return Ok(());
    };
    let latest_parts = version_parts(&release.name).ok_or("Invalid GitKraken release version")?;
    if latest_parts <= current_parts {
        println!("GitKraken {current_ver} is up to date.");
        return Ok(());
    }

    let new_hash = prefetch_unpacked_hash(&release.url_targz)?;
    let updated = replace_in_block(
        &content,
        BLOCK_MARKER,
        &current_ver,
        &release.name,
        &current_hash,
        &new_hash,
    )
    .ok_or("Failed to update gitkraken in dev.nix")?;
    atomic_write(path, updated.as_bytes())?;
    println!("Updated GitKraken from {current_ver} to {}", release.name);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_JSON: &str = r#"{"name":"12.8.0","url_deb":"https://api.gitkraken.dev/releases/production/linux/x64/12.8.0/gitkraken-amd64.deb","url_rpm":"https://api.gitkraken.dev/releases/production/linux/x64/12.8.0/gitkraken-amd64.rpm","url_targz":"https://api.gitkraken.dev/releases/production/linux/x64/12.8.0/gitkraken-amd64.tar.gz"}"#;

    #[test]
    fn parses_real_manifest() {
        let parsed = parse_release(SAMPLE_JSON).expect("valid release JSON");
        assert_eq!(parsed.name, "12.8.0");
        assert_eq!(
            parsed.url_targz,
            "https://api.gitkraken.dev/releases/production/linux/x64/12.8.0/gitkraken-amd64.tar.gz"
        );
    }

    #[test]
    fn rejects_unexpected_url() {
        let bad = r#"{"name":"12.8.0","url_targz":"https://evil.example/gitkraken-amd64.tar.gz"}"#;
        assert!(parse_release(bad).is_none());
    }

    #[test]
    fn replaces_only_gitkraken_block() {
        let nix = r#"      bun = pkgs.bun.overrideAttrs (oldAttrs: rec {
        pname = "bun";
        version = "12.7.0";
        hash = "sha256-old";
      });
      gitkraken = pkgs.gitkraken.overrideAttrs (oldAttrs: rec {
        version = "12.7.0";
        src = pkgs.fetchzip {
          url = "https://api.gitkraken.dev/releases/production/linux/x64/${version}/gitkraken-amd64.tar.gz";
          hash = "sha256-old";
        };
      });
"#;
        let updated = replace_in_block(
            nix,
            BLOCK_MARKER,
            "12.7.0",
            "12.8.0",
            "sha256-old",
            "sha256-new",
        )
        .expect("updated");
        assert!(updated.contains(
            "pname = \"bun\";\n        version = \"12.7.0\";\n        hash = \"sha256-old\";"
        ));
        assert!(updated.contains("gitkraken = pkgs.gitkraken.overrideAttrs (oldAttrs: rec {\n        version = \"12.8.0\";"));
        assert!(updated.contains("hash = \"sha256-new\";"));
    }
}

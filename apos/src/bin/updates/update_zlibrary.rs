use std::fs;
use std::path::Path;
use std::process::Command;

use apos::command::run_cmd;
use apos::state_file::atomic_write;

const DESKTOP_NIX: &str = "modules/hosts/apostrophe/packages/desktop.nix";
const BLOCK_MARKER: &str = "zlibrary =";
const BLOCK_END_MARKER: &str = "\n      });";
const MANIFEST_URL: &str =
    "https://s3proxy-alp.cdn-zlib.sk/swfs_second_public_files/soft/desktop/latest-linux.yml";
const DOWNLOAD_BASE: &str = "https://s3proxy-alp.cdn-zlib.sk/swfs_second_public_files/soft/desktop";

#[derive(Debug, PartialEq, Eq)]
struct Manifest {
    version: String,
    path: String,
    sha512: Option<String>,
}

fn strip_quotes(s: &str) -> &str {
    let trimmed = s.trim();
    if let Some(inner) = trimmed
        .strip_prefix('\'')
        .and_then(|v| v.strip_suffix('\''))
    {
        return inner;
    }
    if let Some(inner) = trimmed.strip_prefix('"').and_then(|v| v.strip_suffix('"')) {
        return inner;
    }
    trimmed
}

fn is_valid_sha512_base64(value: &str) -> bool {
    value.len() == 88
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'/' | b'='))
}

fn is_safe_deb_filename(name: &str) -> bool {
    !name.is_empty() && name.ends_with(".deb") && !name.contains('/') && !name.contains("..")
}

fn parse_manifest(yaml: &str) -> Option<Manifest> {
    let mut version: Option<String> = None;
    let mut path: Option<String> = None;
    let mut top_sha512: Option<String> = None;
    let mut current_file_url: Option<String> = None;
    let mut current_file_sha512: Option<String> = None;
    let mut file_entries: Vec<(String, String)> = Vec::new();
    let mut in_files = false;

    for raw_line in yaml.lines() {
        let trimmed = raw_line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let is_indented = raw_line.starts_with(' ') || raw_line.starts_with('\t');
        if !is_indented {
            if let (Some(url), Some(sha)) = (current_file_url.take(), current_file_sha512.take()) {
                file_entries.push((url, sha));
            }
            in_files = false;
            if let Some(rest) = trimmed.strip_prefix("version:") {
                version = Some(strip_quotes(rest).to_owned());
            } else if let Some(rest) = trimmed.strip_prefix("path:") {
                path = Some(strip_quotes(rest).to_owned());
            } else if let Some(rest) = trimmed.strip_prefix("sha512:") {
                let candidate = strip_quotes(rest);
                if is_valid_sha512_base64(candidate) {
                    top_sha512 = Some(candidate.to_owned());
                }
            } else if trimmed == "files:" {
                in_files = true;
            }
        } else if in_files {
            if let Some(rest) = trimmed.strip_prefix("- url:") {
                if let (Some(url), Some(sha)) =
                    (current_file_url.take(), current_file_sha512.take())
                {
                    file_entries.push((url, sha));
                }
                current_file_url = Some(strip_quotes(rest).to_owned());
            } else if let Some(rest) = trimmed.strip_prefix("url:") {
                current_file_url = Some(strip_quotes(rest).to_owned());
            } else if let Some(rest) = trimmed.strip_prefix("sha512:") {
                let candidate = strip_quotes(rest);
                if is_valid_sha512_base64(candidate) {
                    current_file_sha512 = Some(candidate.to_owned());
                }
            }
        }
    }
    if let (Some(url), Some(sha)) = (current_file_url.take(), current_file_sha512.take()) {
        file_entries.push((url, sha));
    }

    let version = version?;
    version_parts(&version)?;
    let path = path.unwrap_or_else(|| format!("Z-Library_{version}_amd64.deb"));
    if !is_safe_deb_filename(&path) {
        return None;
    }
    let sha512 = top_sha512.or_else(|| {
        file_entries
            .into_iter()
            .find(|(url, _)| url == &path)
            .map(|(_, sha)| sha)
    });
    Some(Manifest {
        version,
        path,
        sha512,
    })
}

fn version_parts(version: &str) -> Option<[u32; 3]> {
    let mut parts = version.split('.');
    let major = parts.next()?.parse().ok()?;
    let minor = parts.next()?.parse().ok()?;
    let patch = parts.next()?.parse().ok()?;
    if parts.next().is_some() {
        return None;
    }
    Some([major, minor, patch])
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

fn fetch_manifest() -> Option<Manifest> {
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
            MANIFEST_URL,
        ],
    )?;
    parse_manifest(&body)
}

fn prefetch_sri_sha512(url: &str) -> Result<String, Box<dyn std::error::Error>> {
    let prefetch = Command::new("nix-prefetch-url")
        .args(["--type", "sha512", url])
        .output()?;
    if !prefetch.status.success() {
        return Err(format!(
            "Could not prefetch {url}: {}",
            String::from_utf8_lossy(&prefetch.stderr).trim()
        )
        .into());
    }
    let raw_hash = String::from_utf8_lossy(&prefetch.stdout).trim().to_owned();
    if raw_hash.is_empty() {
        return Err("nix-prefetch-url returned an empty hash".into());
    }
    if raw_hash.starts_with("sha512-") {
        return Ok(raw_hash);
    }
    let converted = Command::new("nix")
        .args([
            "hash",
            "convert",
            "--hash-algo",
            "sha512",
            "--to",
            "sri",
            &raw_hash,
        ])
        .output()?;
    if !converted.status.success() {
        return Err(format!(
            "Could not convert sha512 hash to SRI: {}",
            String::from_utf8_lossy(&converted.stderr).trim()
        )
        .into());
    }
    let sri = String::from_utf8_lossy(&converted.stdout).trim().to_owned();
    if !sri.starts_with("sha512-") {
        return Err(format!("Unexpected SRI hash output: {sri}").into());
    }
    Ok(sri)
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let path = Path::new(DESKTOP_NIX);
    let content = fs::read_to_string(path)?;
    let (start, end) = find_block_range(&content, BLOCK_MARKER)
        .ok_or("Could not find zlibrary block in desktop.nix")?;
    let block = &content[start..end];
    let current_ver = extract_field(block, "version = \"", "\";")
        .ok_or("Could not parse current Z-Library version")?;
    let current_hash =
        extract_field(block, "hash = \"", "\";").ok_or("Could not parse current Z-Library hash")?;
    let current_parts = version_parts(&current_ver).ok_or("Invalid pinned Z-Library version")?;

    let Some(manifest) = fetch_manifest() else {
        eprintln!("Could not check for Z-Library releases. Keeping {current_ver}.");
        return Ok(());
    };
    let latest_parts =
        version_parts(&manifest.version).ok_or("Invalid Z-Library release version")?;
    if latest_parts <= current_parts {
        println!("Z-Library {current_ver} is up to date.");
        return Ok(());
    }

    let expected_filename = format!("Z-Library_{}_amd64.deb", manifest.version);
    if manifest.path != expected_filename {
        return Err(format!(
            "Unexpected Z-Library artifact filename '{}' (expected '{expected_filename}')",
            manifest.path
        )
        .into());
    }

    let new_hash = match manifest.sha512 {
        Some(b64) => format!("sha512-{b64}"),
        None => {
            let url = format!("{DOWNLOAD_BASE}/{}", manifest.path);
            prefetch_sri_sha512(&url)?
        }
    };

    let updated = replace_in_block(
        &content,
        BLOCK_MARKER,
        &current_ver,
        &manifest.version,
        &current_hash,
        &new_hash,
    )
    .ok_or("Failed to update zlibrary in desktop.nix")?;
    atomic_write(path, updated.as_bytes())?;
    println!(
        "Updated Z-Library from {current_ver} to {}",
        manifest.version
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_YAML: &str = "\
version: 3.3.3
files:
  - url: Z-Library_3.3.3_amd64.deb
    sha512: u0tLEVYbtMlTkHK0wodcxyNuovPvjbdVoo9Mj9DcTZToCjOR2vwz8uV7GHRqypr0g7rS+q42Q3BrDxR0gfrOSg==
    size: 206355888
  - url: Z-Library-3.3.3.x86_64.rpm
    sha512: uTdcl8b880b8sXQBbIrRcHuauhG68ngFvH/TLNeQScY6pr1yC8p1pyYH3IBBE+S2YPFoXyhPANl6nql6XXRbrA==
    size: 150295881
path: Z-Library_3.3.3_amd64.deb
sha512: u0tLEVYbtMlTkHK0wodcxyNuovPvjbdVoo9Mj9DcTZToCjOR2vwz8uV7GHRqypr0g7rS+q42Q3BrDxR0gfrOSg==
releaseDate: '2026-12-16T23:21:20.249Z'
";

    #[test]
    fn parses_real_manifest() {
        let parsed = parse_manifest(SAMPLE_YAML).expect("valid manifest");
        assert_eq!(parsed.version, "3.3.3");
        assert_eq!(parsed.path, "Z-Library_3.3.3_amd64.deb");
        assert_eq!(
            parsed.sha512.as_deref(),
            Some(
                "u0tLEVYbtMlTkHK0wodcxyNuovPvjbdVoo9Mj9DcTZToCjOR2vwz8uV7GHRqypr0g7rS+q42Q3BrDxR0gfrOSg=="
            )
        );
    }

    #[test]
    fn falls_back_to_files_entry_sha512() {
        let yaml = "\
version: 3.4.0
files:
  - url: Z-Library_3.4.0_amd64.deb
    sha512: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==
path: Z-Library_3.4.0_amd64.deb
";
        let parsed = parse_manifest(yaml).expect("valid manifest");
        assert_eq!(
            parsed.sha512.as_deref(),
            Some(
                "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
            )
        );
    }

    #[test]
    fn rejects_unsafe_path() {
        let yaml = "\
version: 3.4.0
path: ../evil.deb
";
        assert!(parse_manifest(yaml).is_none());
    }

    #[test]
    fn replaces_only_zlibrary_block() {
        let nix = "\
      blenderBin = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = \"blender-bin\";
        version = \"3.3.3\";
        hash = \"sha512-old\";
        meta.mainProgram = \"blender\";
      });
      zlibrary = pkgs.stdenv.mkDerivation (finalAttrs: {
        pname = \"z-library\";
        version = \"3.3.3\";
        src = pkgs.fetchurl {
          url = \"https://example.invalid/Z-Library_${finalAttrs.version}_amd64.deb\";
          hash = \"sha512-old\";
        };
        meta = {
          mainProgram = \"z-library\";
        };
      });
";
        let updated = replace_in_block(
            nix,
            BLOCK_MARKER,
            "3.3.3",
            "3.4.1",
            "sha512-old",
            "sha512-new",
        )
        .expect("updated");
        assert!(updated.contains(
            "pname = \"blender-bin\";\n        version = \"3.3.3\";\n        hash = \"sha512-old\";"
        ));
        assert!(updated.contains("pname = \"z-library\";\n        version = \"3.4.1\";"));
        assert!(updated.contains("hash = \"sha512-new\";"));
    }
}

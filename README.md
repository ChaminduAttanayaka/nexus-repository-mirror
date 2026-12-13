# Nexus Repository Mirror

[![ci](https://github.com/ChaminduAttanayaka/nexus-repository-mirror/actions/workflows/ci.yml/badge.svg)](https://github.com/ChaminduAttanayaka/nexus-repository-mirror/actions/workflows/ci.yml)

A lightweight Bash utility for mirroring assets from one Sonatype Nexus Repository to another while preserving repository-relative paths.

## Architecture

```mermaid
flowchart LR
    E[[Credentials from environment variables]] --> M[nexus-mirror.sh]
    S[(Source Nexus repository)] -->|REST search API, paged by continuation token| M
    M --> LOOP{For each asset}
    LOOP -->|download with retries| W[Local work directory]
    LOOP -->|HTTP 404 on source| SK[skipped.txt]
    W -->|PUT upload with retries| D[(Destination Nexus repository)]
    W -->|upload OK: delete local copy| LOOP
    W -.->|download or upload failed| F[failed.txt, exit code 2]
    M --> LOG[mirror.log]
```

The script discovers assets through the Nexus REST API, downloads each asset to a temporary working directory, uploads it to the destination repository, removes successful local copies, and records failed or skipped items.

## Features

- Mirrors all assets returned by the Nexus Repository REST API
- Supports Nexus continuation-token pagination
- Preserves repository-relative artifact paths
- Retries download and upload operations
- Skips HTTP 404 assets without stopping the entire run
- Tracks successful, failed, and skipped transfers
- Writes a timestamped execution log
- Removes successfully transferred local files
- Uses environment variables instead of hard-coded credentials
- Optional support for environments using self-signed TLS certificates

## Requirements

- Bash 4+
- `curl`
- `jq`
- Network access to both Nexus Repository servers
- Read permission on the source repository
- Upload/write permission on the destination repository

## Repository Structure

```text
.
├── scripts/
│   └── nexus-mirror.sh
├── .env.example
├── .gitignore
├── LICENSE
└── README.md
```

## Configuration

Copy the example environment file:

```bash
cp .env.example .env
```

Edit `.env` with your Nexus values.

```bash
SRC_URL=https://nexus-source.example.com
DST_URL=https://nexus-destination.example.com

SRC_REPO=maven-snapshots
DST_REPO=maven-snapshots

SRC_USER=your-source-user
SRC_PASS=your-source-password
DST_USER=your-destination-user
DST_PASS=your-destination-password

WORKDIR=/tmp/nexus-mirror
CURL_INSECURE=false
```

Load the configuration:

```bash
set -a
source .env
set +a
```

## Usage

Make the script executable:

```bash
chmod +x scripts/nexus-mirror.sh
```

Run it:

```bash
./scripts/nexus-mirror.sh
```

At completion, runtime details are stored under `WORKDIR`:

```text
assets.txt
mirror.log
failed.txt
skipped.txt
```

## TLS

The recommended configuration is:

```bash
CURL_INSECURE=false
```

If you are testing against Nexus servers using self-signed or otherwise untrusted certificates, you can temporarily set:

```bash
CURL_INSECURE=true
```

Disabling certificate verification should not be used for normal production traffic.

## Security

Do not commit credentials, API tokens, internal-only hostnames, certificates, `.env` files, or generated logs.

For CI/CD, store credentials in your CI secret manager and expose them to the script as environment variables.

If credentials have ever been committed to Git, removing them from the latest file is not sufficient. Rotate the credentials and remove the secret from Git history before publishing the repository.

## Exit Behavior

The script exits immediately for missing required configuration or if no source assets are discovered.

Per-asset transfer failures are recorded and processing continues so remaining assets can still be attempted.

## License

MIT License. See [LICENSE](LICENSE).

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | All assets mirrored (404s on the source are counted as skipped) |
| `1` | Missing configuration, or no assets found in the source repository |
| `2` | Mirroring finished but one or more assets failed; see `failed.txt` |


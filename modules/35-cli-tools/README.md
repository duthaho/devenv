# 35-cli-tools

Optional CLI tools in one submenu: `wrangler`, `cloudflared`, `aws`, `kubectl`,
`helm`, and `opentofu`. All start unchecked. An empty selection installs nothing.

## Install and migration

Select tools in the menu, or set any of the existing variables to `1`:
`DEVENV_CLOUD_WRANGLER`, `DEVENV_CLOUD_CLOUDFLARED`, `DEVENV_CLOUD_AWS`,
`DEVENV_PLATFORM_KUBECTL`, `DEVENV_PLATFORM_HELM`, `DEVENV_PLATFORM_OPENTOFU`.
Run `devenv up --only 35-cli-tools` (PowerShell: `devenv up -Only 35-cli-tools`).

The `.done` marker includes tool selections and skip flags. Adding a tool or
removing an install skip reruns the module without `--force`; existing tools
remain idempotent. Reconfiguring the menu clears unchecked tool flags, even
when inherited from the environment. Unchecking never uninstalls a tool.

For one release, `--only 35-cloud-cli` and `--only 45-platform-cli` (also `--skip`
and `--from`, or PowerShell equivalents) alias this combined module. Either
alias uses all six selection flags; old markers do not block the new module.
A legacy `--skip` alias therefore skips the entire combined module. Use
`DEVENV_SKIP_PLATFORM_CLI_INSTALL=1` to skip only the three platform tools.

## Sources and verification

- [Wrangler](https://developers.cloudflare.com/workers/wrangler/install-and-update/)
  is installed with `npm install -g wrangler` and needs Node/npm from
  `30-toolchains` (mise).
- [cloudflared](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/downloads/)
  uses Homebrew on macOS, Cloudflare's official apt/dnf repositories on
  Debian/Ubuntu and Fedora-family Linux, the distro package on Arch, and
  winget package `Cloudflare.cloudflared` on Windows.
- [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
  uses AWS's official `.pkg` on macOS, a signed AWS bundle on Linux
  (`x86_64` and `aarch64`), and AWS's official MSI on Windows. The Linux
  installer verifies the bundle signature against AWS CLI Team key fingerprint
  `FB5D B77F D5C1 18B8 0511 ADA8 A631 0ACC 4672 475C` before installing.

- [kubectl](https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/)
  uses Homebrew on macOS, the `pkgs.k8s.io` apt/rpm repository minor defined in
  `config/tool-versions.txt` on Debian/Ubuntu and Fedora-family Linux, and
  `kubectl` from
  Arch's official repositories. Windows uses winget package
  `Kubernetes.kubectl`.
- [Helm](https://helm.sh/docs/intro/install/) uses Homebrew on macOS, the
  Buildkite-hosted Helm apt repository with its published key fingerprint on
  Debian/Ubuntu, distro packages on Fedora family/Arch Linux, and winget
  package `Helm.Helm` on Windows.
- [OpenTofu](https://opentofu.org/docs/intro/install/) uses Homebrew on macOS,
  OpenTofu's signed official apt/dnf repositories on Debian/Ubuntu and
  Fedora-family Linux, the Arch package, and winget package
  `OpenTofu.OpenTofu` on Windows.

## Version policy

`config/tool-versions.txt` is the shared source of truth for Wrangler and AWS
CLI versions. Entries currently use `latest`, preserving the existing install
commands. To pin AWS CLI, set its exact `X.Y.Z` version and add a lower-case
SHA-256 for every listed artifact (calculate it with `sha256sum` after
downloading); the installer verifies it before extraction or execution.

## Authentication

The bootstrap does not log in, create a tunnel, or write credentials. Configure
authentication after installation using `CLOUDFLARE_API_TOKEN` for Cloudflare
API operations or `TUNNEL_TOKEN` for a managed tunnel, where appropriate.
For AWS, configure credentials separately with `AWS_PROFILE`, `AWS_REGION`,
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, and `AWS_SESSION_TOKEN` as
appropriate. The bootstrap never runs `aws configure` or `aws sso login`.

## Configuration and safety

The bootstrap never creates, edits, or reads a cluster, state backend, or
kubeconfig. It does not run `kubectl`, `helm`, or `tofu` commands other than
version checks. Set `KUBECONFIG` yourself after installation if you need a
non-default Kubernetes configuration.

## CI and troubleshooting

- `DEVENV_SKIP_NPM_INSTALL=1` skips global npm installs, including Wrangler.
- `DEVENV_SKIP_WRANGLER_INSTALL=1` skips only Wrangler.
- `DEVENV_SKIP_CLOUDFLARED_INSTALL=1` skips only cloudflared.
- `DEVENV_SKIP_AWS_CLI_INSTALL=1` skips only AWS CLI v2.

- `DEVENV_SKIP_PLATFORM_CLI_INSTALL=1` skips kubectl, Helm and OpenTofu only; cloud tools are unaffected.
- `DEVENV_SKIP_KUBECTL_INSTALL=1` skips only kubectl.
- `DEVENV_SKIP_HELM_INSTALL=1` skips only Helm.
- `DEVENV_SKIP_OPENTOFU_INSTALL=1` skips only OpenTofu.
- `devenv doctor` reports every tool independently.

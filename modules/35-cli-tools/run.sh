#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck disable=SC1091
. "$ROOT/lib/log.sh"
# shellcheck disable=SC1091
. "$ROOT/lib/os.sh"
. "$ROOT/lib/versions.sh"

install_wrangler() {
  [ "${DEVENV_CLOUD_WRANGLER:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_NPM_INSTALL:-0}" = "1" ] || [ "${DEVENV_SKIP_WRANGLER_INSTALL:-0}" = "1" ]; then
    log_info 'wrangler install skipped (DEVENV_SKIP_NPM_INSTALL or DEVENV_SKIP_WRANGLER_INSTALL)'
    return 0
  fi
  if command -v wrangler >/dev/null 2>&1; then
    local installed drift
    installed="$(wrangler --version 2>/dev/null | head -n1)"
    drift="$(devenv_tool_drift wrangler "$installed")"
    [ -z "$drift" ] || log_warn "wrangler $installed; manifest $drift; run: npm install -g $(devenv_npm_spec wrangler)"
    log_info "wrangler $installed already installed"
    return 0
  fi
  if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
    log_warn 'Node/npm not on PATH; install Node via 30-toolchains, then re-run --force --only 35-cli-tools.'
    return 0
  fi
  local spec
  spec="$(devenv_npm_spec wrangler)"
  log_info "npm install -g $spec"
  npm install -g "$spec" >/dev/null
  if ! command -v wrangler >/dev/null 2>&1 || ! wrangler --version >/dev/null 2>&1; then
    log_err "Wrangler installation completed but 'wrangler --version' is unavailable. Restart the shell to refresh mise shims, then re-run --force --only 35-cli-tools."
    return 1
  fi
  drift="$(devenv_tool_drift wrangler "$(wrangler --version 2>/dev/null | head -n1)")"
  [ -z "$drift" ] || { log_err "wrangler version mismatch: $drift"; return 1; }
  log_info "wrangler $(wrangler --version | head -n1) installed"
}

install_cloudflared_apt() {
  log_info 'Adding official Cloudflare apt repository for cloudflared'
  sudo install -m 0755 -d /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-public-v2.gpg | sudo tee /usr/share/keyrings/cloudflare-public-v2.gpg >/dev/null
  echo 'deb [signed-by=/usr/share/keyrings/cloudflare-public-v2.gpg] https://pkg.cloudflare.com/cloudflared any main' | sudo tee /etc/apt/sources.list.d/cloudflared.list >/dev/null
  sudo apt-get update -qq
  sudo apt-get install -y cloudflared
}

install_cloudflared() {
  [ "${DEVENV_CLOUD_CLOUDFLARED:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_CLOUDFLARED_INSTALL:-0}" = "1" ]; then
    log_info 'cloudflared install skipped (DEVENV_SKIP_CLOUDFLARED_INSTALL)'
    return 0
  fi
  if command -v cloudflared >/dev/null 2>&1; then
    log_info "cloudflared $(cloudflared --version 2>/dev/null | head -n1) already installed"
    return 0
  fi

  case "$(devenv_os)" in
    mac)
      log_info 'brew install cloudflared'
      brew install cloudflared
      ;;
    linux|wsl)
      case "$(devenv_distro)" in
        ubuntu|debian) install_cloudflared_apt ;;
        fedora|rhel|centos)
          log_info 'Adding official Cloudflare dnf repository for cloudflared'
          sudo dnf config-manager --add-repo https://pkg.cloudflare.com/cloudflared-ascii.repo
          sudo dnf install -y cloudflared
          ;;
        arch|manjaro)
          log_info 'pacman: install cloudflared'
          sudo pacman -S --needed --noconfirm cloudflared
          ;;
        *) log_err "Unsupported Linux distro for cloudflared: $(devenv_distro)"; return 1 ;;
      esac
      ;;
    *) log_err 'cloudflared installation is only supported on macOS and Linux from run.sh'; return 1 ;;
  esac
  if ! command -v cloudflared >/dev/null 2>&1 || ! cloudflared --version >/dev/null 2>&1; then
    log_err "cloudflared installation completed but 'cloudflared --version' is unavailable."
    return 1
  fi
  log_info "cloudflared $(cloudflared --version | head -n1) installed"
}

aws_cli_version() {
  command -v aws >/dev/null 2>&1 || return 1
  aws --version 2>&1 | head -n1
}

install_aws_cli_linux() (
  local arch archive signature gpg_home tmp_dir tool url
  tmp_dir=""
  trap '[ -z "$tmp_dir" ] || rm -rf "$tmp_dir"' EXIT
  case "$(uname -m)" in
    x86_64) arch=x86_64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) log_err "Unsupported Linux architecture for AWS CLI v2: $(uname -m)"; return 1 ;;
  esac
  for tool in curl gpg unzip; do
    command -v "$tool" >/dev/null 2>&1 || { log_err "AWS CLI v2 needs $tool to verify and install the official bundle."; return 1; }
  done
  tmp_dir="$(mktemp -d)"
  archive="$tmp_dir/awscliv2.zip"
  signature="$archive.sig"
  gpg_home="$tmp_dir/gnupg"
  mkdir -m 700 "$gpg_home"
  url="$(devenv_awscli_url "linux-${arch}")"
  log_info "Downloading official AWS CLI v2 bundle for ${arch}"
  curl -fsSL "$url" -o "$archive"
  devenv_verify_sha256 "$archive" awscli "linux-${arch}"
  curl -fsSL "${url}.sig" -o "$signature"
  gpg --batch --homedir "$gpg_home" --import "$HERE/aws-cli-public-key.asc" >/dev/null 2>&1
  gpg --batch --homedir "$gpg_home" --verify "$signature" "$archive"
  unzip -q "$archive" -d "$tmp_dir"
  sudo "$tmp_dir/aws/install" --update
)

install_aws_cli_macos() (
  local pkg pkg_dir
  pkg_dir=""
  trap '[ -z "$pkg_dir" ] || rm -rf "$pkg_dir"' EXIT
  pkg_dir="$(mktemp -d)"
  pkg="$pkg_dir/AWSCLIV2.pkg"
  log_info 'Downloading official AWS CLI v2 macOS package'
  curl -fsSL "$(devenv_awscli_url macos)" -o "$pkg"
  devenv_verify_sha256 "$pkg" awscli macos
  sudo installer -pkg "$pkg" -target /
)

install_aws_cli() {
  [ "${DEVENV_CLOUD_AWS:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_AWS_CLI_INSTALL:-0}" = "1" ]; then
    log_info 'AWS CLI install skipped (DEVENV_SKIP_AWS_CLI_INSTALL)'
    return 0
  fi
  local version
  if version="$(aws_cli_version)"; then
    if [[ "$version" == aws-cli/2.* ]]; then
      local drift
      drift="$(devenv_tool_drift awscli "$version")"
      [ -z "$drift" ] || log_warn "AWS CLI $version; manifest $drift; run: $(devenv_awscli_url linux-x86_64)"
      log_info "AWS CLI $version already installed"
      return 0
    fi
    log_warn "AWS CLI v1 detected ($version); not replacing it automatically. Remove v1, then re-run --force --only 35-cli-tools."
    return 0
  fi
  case "$(devenv_os)" in
    mac) install_aws_cli_macos ;;
    linux|wsl) install_aws_cli_linux ;;
    *) log_err 'AWS CLI v2 installation is only supported on macOS and Linux from run.sh'; return 1 ;;
  esac
  if ! version="$(aws_cli_version)" || [[ "$version" != aws-cli/2.* ]]; then
    log_err "AWS CLI installation completed but 'aws --version' did not report v2."
    return 1
  fi
  drift="$(devenv_tool_drift awscli "$version")"
  [ -z "$drift" ] || { log_err "AWS CLI version mismatch: $drift"; return 1; }
  log_info "AWS CLI $version installed"
}

KUBECTL_REPO_MINOR="$(devenv_tool_get kubectl version)"

install_kubectl() {
  [ "${DEVENV_PLATFORM_KUBECTL:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_PLATFORM_CLI_INSTALL:-0}" = "1" ] || [ "${DEVENV_SKIP_KUBECTL_INSTALL:-0}" = "1" ]; then log_info 'kubectl install skipped (DEVENV_SKIP_PLATFORM_CLI_INSTALL or DEVENV_SKIP_KUBECTL_INSTALL)'; return 0; fi
  if command -v kubectl >/dev/null 2>&1; then log_info "kubectl $(kubectl version --client --output=yaml 2>/dev/null | awk '/gitVersion:/ {print $2; exit}') already installed"; return 0; fi
  case "$(devenv_os):$(devenv_distro)" in
    mac:*) brew install kubectl ;;
    linux:ubuntu|linux:debian|wsl:ubuntu|wsl:debian) install_kubectl_apt ;;
    linux:fedora|linux:rhel|linux:centos|wsl:fedora|wsl:rhel|wsl:centos) install_kubectl_dnf ;;
    linux:arch|linux:manjaro|wsl:arch|wsl:manjaro) sudo pacman -S --needed --noconfirm kubectl ;;
    *) log_err "Unsupported OS/distro for kubectl: $(devenv_os)/$(devenv_distro)"; return 1 ;;
  esac
  if ! command -v kubectl >/dev/null 2>&1 || ! kubectl version --client >/dev/null 2>&1; then
    log_err "kubectl installation completed but 'kubectl version --client' is unavailable."
    return 1
  fi
  log_info 'kubectl installed'
}

install_kubectl_apt() {
  sudo apt-get update -qq
  sudo apt-get install -y apt-transport-https ca-certificates curl gnupg
  sudo install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${KUBECTL_REPO_MINOR}/deb/Release.key" |
    sudo gpg --batch --yes --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  sudo chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBECTL_REPO_MINOR}/deb/ /" |
    sudo tee /etc/apt/sources.list.d/kubernetes.list >/dev/null
  sudo chmod 644 /etc/apt/sources.list.d/kubernetes.list
  sudo apt-get update -qq
  sudo apt-get install -y kubectl
}

install_kubectl_dnf() {
  printf '%s\n' \
    '[kubernetes]' \
    'name=Kubernetes' \
    "baseurl=https://pkgs.k8s.io/core:/stable:/v${KUBECTL_REPO_MINOR}/rpm/" \
    'enabled=1' \
    'gpgcheck=1' \
    "gpgkey=https://pkgs.k8s.io/core:/stable:/v${KUBECTL_REPO_MINOR}/rpm/repodata/repomd.xml.key" |
    sudo tee /etc/yum.repos.d/kubernetes.repo >/dev/null
  sudo dnf install -y kubectl
}

install_helm() {
  [ "${DEVENV_PLATFORM_HELM:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_PLATFORM_CLI_INSTALL:-0}" = "1" ] || [ "${DEVENV_SKIP_HELM_INSTALL:-0}" = "1" ]; then log_info 'Helm install skipped (DEVENV_SKIP_PLATFORM_CLI_INSTALL or DEVENV_SKIP_HELM_INSTALL)'; return 0; fi
  if command -v helm >/dev/null 2>&1; then log_info "Helm $(helm version --short 2>/dev/null) already installed"; return 0; fi
  case "$(devenv_os):$(devenv_distro)" in
    mac:*) brew install helm ;;
    linux:ubuntu|linux:debian|wsl:ubuntu|wsl:debian)
      install_helm_apt
      ;;
    linux:fedora|linux:rhel|linux:centos|wsl:fedora|wsl:rhel|wsl:centos)
      sudo dnf install -y helm ;;
    linux:arch|linux:manjaro|wsl:arch|wsl:manjaro) sudo pacman -S --needed --noconfirm helm ;;
    *) log_err "Unsupported OS/distro for Helm: $(devenv_os)/$(devenv_distro)"; return 1 ;;
  esac
  if ! command -v helm >/dev/null 2>&1 || ! helm version --short >/dev/null 2>&1; then
    log_err "Helm installation completed but 'helm version --short' is unavailable."
    return 1
  fi
  log_info 'Helm installed'
}

install_helm_apt() (
  local key key_id tmp_dir
  tmp_dir="$(mktemp -d)"
  trap 'rm -rf "$tmp_dir"' EXIT
  key="$tmp_dir/helm.asc"
  key_id='DDF78C3E6EBB2D2CC223C95C62BA89D07698DBC6'
  sudo apt-get update -qq
  sudo apt-get install -y curl gpg
  curl -fsSL https://packages.buildkite.com/helm-linux/helm-debian/gpgkey > "$key"
  if [ "$(gpg --batch --import-options=show-only --with-colons "$key" | awk -F: '$1 == "fpr" {print $10; exit}')" != "$key_id" ]; then
    log_err 'Unexpected Helm apt key fingerprint'
    return 1
  fi
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo install -m 0644 "$key" /etc/apt/keyrings/helm.asc
  printf '%s\n' \
    'Types: deb' \
    'URIs: https://packages.buildkite.com/helm-linux/helm-debian/any/' \
    'Suites: any' \
    'Components: main' \
    'Signed-By: /etc/apt/keyrings/helm.asc' |
    sudo tee /etc/apt/sources.list.d/helm-stable-debian.sources >/dev/null
  sudo apt-get update -qq
  sudo apt-get install -y helm
)

install_opentofu() {
  [ "${DEVENV_PLATFORM_OPENTOFU:-0}" = "1" ] || return 0
  if [ "${DEVENV_SKIP_PLATFORM_CLI_INSTALL:-0}" = "1" ] || [ "${DEVENV_SKIP_OPENTOFU_INSTALL:-0}" = "1" ]; then log_info 'OpenTofu install skipped (DEVENV_SKIP_PLATFORM_CLI_INSTALL or DEVENV_SKIP_OPENTOFU_INSTALL)'; return 0; fi
  if command -v tofu >/dev/null 2>&1; then log_info "OpenTofu $(tofu version 2>/dev/null | head -n1) already installed"; return 0; fi
  case "$(devenv_os):$(devenv_distro)" in
    mac:*) brew install opentofu ;;
    linux:ubuntu|linux:debian|wsl:ubuntu|wsl:debian)
      sudo apt-get update -qq && sudo apt-get install -y ca-certificates curl gnupg
      sudo install -m 0755 -d /etc/apt/keyrings
      curl -fsSL https://get.opentofu.org/opentofu.gpg | sudo tee /etc/apt/keyrings/opentofu.gpg >/dev/null
      curl -fsSL https://packages.opentofu.org/opentofu/tofu/gpgkey |
        sudo gpg --no-tty --batch --yes --dearmor -o /etc/apt/keyrings/opentofu-repo.gpg
      sudo chmod a+r /etc/apt/keyrings/opentofu.gpg /etc/apt/keyrings/opentofu-repo.gpg
      printf '%s\n' \
        'deb [signed-by=/etc/apt/keyrings/opentofu.gpg,/etc/apt/keyrings/opentofu-repo.gpg] https://packages.opentofu.org/opentofu/tofu/any/ any main' \
        'deb-src [signed-by=/etc/apt/keyrings/opentofu.gpg,/etc/apt/keyrings/opentofu-repo.gpg] https://packages.opentofu.org/opentofu/tofu/any/ any main' |
        sudo tee /etc/apt/sources.list.d/opentofu.list >/dev/null
      sudo chmod a+r /etc/apt/sources.list.d/opentofu.list
      sudo apt-get update -qq && sudo apt-get install -y tofu ;;
    linux:fedora|linux:rhel|linux:centos|wsl:fedora|wsl:rhel|wsl:centos)
      printf '%s\n' \
        '[opentofu]' \
        'name=opentofu' \
        "baseurl=https://packages.opentofu.org/opentofu/tofu/rpm_any/rpm_any/\$basearch" \
        'repo_gpgcheck=0' \
        'gpgcheck=1' \
        'enabled=1' \
        'gpgkey=https://get.opentofu.org/opentofu.gpg' \
        '       https://packages.opentofu.org/opentofu/tofu/gpgkey' \
        'sslverify=1' \
        'sslcacert=/etc/pki/tls/certs/ca-bundle.crt' \
        'metadata_expire=300' |
        sudo tee /etc/yum.repos.d/opentofu.repo >/dev/null
      sudo dnf install -y tofu ;;
    linux:arch|linux:manjaro|wsl:arch|wsl:manjaro) sudo pacman -S --needed --noconfirm opentofu ;;
    *) log_err "Unsupported OS/distro for OpenTofu: $(devenv_os)/$(devenv_distro)"; return 1 ;;
  esac
  if ! command -v tofu >/dev/null 2>&1 || ! tofu version >/dev/null 2>&1; then
    log_err "OpenTofu installation completed but 'tofu version' is unavailable."
    return 1
  fi
  log_info 'OpenTofu installed'
}

if [ "${DEVENV_CLOUD_WRANGLER:-0}${DEVENV_CLOUD_CLOUDFLARED:-0}${DEVENV_CLOUD_AWS:-0}${DEVENV_PLATFORM_KUBECTL:-0}${DEVENV_PLATFORM_HELM:-0}${DEVENV_PLATFORM_OPENTOFU:-0}" = "000000" ]; then
  log_info '35-cli-tools skipped (no tools selected)'
  exit 0
fi
install_wrangler
install_cloudflared
install_aws_cli
install_kubectl
install_helm
install_opentofu
log_info '35-cli-tools: done'

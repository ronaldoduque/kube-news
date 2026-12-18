#!/usr/bin/env bash
# prepara-lab-kind.sh
# Prepara uma VM Rocky/RHEL 10 para o lab com Docker + kind + kubectl.
# Pode ser rodado varias vezes (idempotente): o que ja existe e' pulado.
#
# Uso (como root):
#   ./prepara-lab-kind.sh                      # usa os padroes abaixo
#   HOSTNAME_LAB=lab-k8s USUARIO=ronaldo ./prepara-lab-kind.sh
#   ./prepara-lab-kind.sh --sem-update         # pula o dnf update

set -euo pipefail
export PATH="$PATH:/usr/local/bin"

HOSTNAME_LAB="${HOSTNAME_LAB:-lab-k8s}"
USUARIO="${USUARIO:-ronaldo}"
KIND_VERSION="${KIND_VERSION:-v0.27.0}"
FAZ_UPDATE=1

for arg in "$@"; do
  case "$arg" in
    --sem-update) FAZ_UPDATE=0 ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    *) echo "Opcao desconhecida: $arg" >&2; exit 1 ;;
  esac
done

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[1;32mok\033[0m  %s\n' "$*"; }
skip() { printf '    \033[1;33mpulado\033[0m  %s\n' "$*"; }

if [[ $EUID -ne 0 ]]; then
  echo "Rode como root (ou com sudo)." >&2
  exit 1
fi

# ---------------------------------------------------------------- Fase A
log "A1. Hostname"
if [[ "$(hostnamectl --static)" == "$HOSTNAME_LAB" ]]; then
  skip "hostname ja e' $HOSTNAME_LAB"
else
  hostnamectl set-hostname "$HOSTNAME_LAB"
  ok "hostname definido: $HOSTNAME_LAB"
fi

log "A2. Atualizacao e pacotes basicos"
if [[ $FAZ_UPDATE -eq 1 ]]; then
  dnf -y update
else
  skip "dnf update (--sem-update)"
fi
# iptables-nft: necessario para o Docker subir no Rocky 10
dnf -y install iptables-nft curl git vim-enhanced tar
ok "pacotes basicos instalados"

log "A3. Limites do inotify (evita kubelet caindo com varios nos)"
cat > /etc/sysctl.d/99-kind.conf <<'EOF'
fs.inotify.max_user_instances=512
fs.inotify.max_user_watches=524288
EOF
sysctl --system >/dev/null
ok "$(sysctl -n fs.inotify.max_user_instances) instancias / $(sysctl -n fs.inotify.max_user_watches) watches"

log "A4. Usuario $USUARIO"
if id "$USUARIO" &>/dev/null; then
  skip "usuario $USUARIO ja existe"
else
  useradd -m -G wheel "$USUARIO"
  ok "usuario criado. Defina a senha agora:"
  passwd "$USUARIO"
fi

# ---------------------------------------------------------------- Fase B
log "B1. Docker Engine"
if command -v docker &>/dev/null; then
  skip "docker ja instalado ($(docker --version))"
else
  curl -fsSL https://download.docker.com/linux/centos/docker-ce.repo \
    -o /etc/yum.repos.d/docker-ce.repo
  dnf -y install docker-ce docker-ce-cli containerd.io \
    docker-buildx-plugin docker-compose-plugin
  ok "docker instalado"
fi

systemctl enable --now docker
# No Rocky 10 o Docker so' funciona direito com o firewalld reiniciado
# depois do iptables-nft (erro INVALID_IPV: 'ipv4').
if systemctl is-active --quiet firewalld; then
  systemctl restart firewalld
  systemctl restart docker
  ok "firewalld e docker reiniciados"
fi

log "B2. Usuario $USUARIO no grupo docker"
if id -nG "$USUARIO" | grep -qw docker; then
  skip "$USUARIO ja esta no grupo docker"
else
  usermod -aG docker "$USUARIO"
  ok "adicionado (vale no proximo login)"
fi

# ---------------------------------------------------------------- Fase C
log "C1. kind $KIND_VERSION"
if command -v kind &>/dev/null; then
  skip "kind ja instalado ($(kind --version))"
else
  curl -fsSLo /tmp/kind "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-amd64"
  install -m 0755 /tmp/kind /usr/local/bin/kind
  rm -f /tmp/kind
  ok "kind instalado"
fi

log "C2. kubectl"
if command -v kubectl &>/dev/null; then
  skip "kubectl ja instalado"
else
  KUBE_VER="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/${KUBE_VER}/bin/linux/amd64/kubectl"
  install -m 0755 /tmp/kubectl /usr/local/bin/kubectl
  rm -f /tmp/kubectl
  ok "kubectl $KUBE_VER instalado"
fi

# ---------------------------------------------------------------- Teste
log "Verificacao final"
docker --version
kind --version
kubectl version --client
docker run --rm hello-world | sed -n '1,3p'

cat <<EOF

Pronto. Proximos passos:
  1. Saia e entre de novo como $USUARIO (para o grupo docker valer).
  2. Teste:  docker ps
  3. Crie o cluster:  kind create cluster --name meucluster --config kind-config.yaml
EOF

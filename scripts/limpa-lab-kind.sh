#!/usr/bin/env bash
# limpa-lab-kind.sh
# Apaga o que o lab com kind criou. Dois niveis:
#
#   ./limpa-lab-kind.sh            NIVEL 1: apaga clusters kind, containers,
#                                  volumes e redes do Docker.
#                                  Docker, kind e kubectl continuam instalados.
#
#   ./limpa-lab-kind.sh --total    NIVEL 2: faz o nivel 1 e tambem remove o
#                                  Docker, o kind, o kubectl, o ~/.kube e o
#                                  ajuste de inotify.
#
# NAO apaga as IMAGENS do Docker (suas imagens e a do no do kind ficam em
# /var/lib/docker e voltam se o Docker for reinstalado).
# NAO mexe em: usuarios, hostname, rede, codigo-fonte (git) e o sistema.
# Use --sim para nao pedir confirmacao.

set -uo pipefail
export PATH="$PATH:/usr/local/bin"

TOTAL=0
SIM=0
for arg in "$@"; do
  case "$arg" in
    --total) TOTAL=1 ;;
    --sim)   SIM=1 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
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

# --------------------------------------------------------- Confirmacao
echo "ISTO E IRREVERSIVEL."
if [[ $TOTAL -eq 1 ]]; then
  echo "Nivel 2 (--total): vai apagar clusters e TODOS os containers, volumes"
  echo "e redes, e DESINSTALAR Docker, kind e kubectl. As imagens sao mantidas."
else
  echo "Nivel 1: vai apagar clusters kind e TODOS os containers, volumes"
  echo "e redes do Docker desta maquina. As imagens sao mantidas."
fi
if [[ $SIM -ne 1 ]]; then
  read -r -p 'Digite "apagar" para continuar: ' resp
  [[ "$resp" == "apagar" ]] || { echo "Cancelado."; exit 1; }
fi

# --------------------------------------------------------- Nivel 1
log "1. Clusters kind"
if command -v kind &>/dev/null; then
  clusters="$(kind get clusters 2>/dev/null || true)"
  if [[ -n "$clusters" && "$clusters" != "No kind clusters found." ]]; then
    kind delete clusters --all
    ok "clusters removidos"
  else
    skip "nenhum cluster kind"
  fi
else
  skip "kind nao instalado"
fi

log "2. Docker: containers, volumes e redes (imagens mantidas)"
if command -v docker &>/dev/null && systemctl is-active --quiet docker; then
  ids="$(docker ps -aq)"
  if [[ -n "$ids" ]]; then
    # shellcheck disable=SC2086
    docker rm -f $ids >/dev/null
    ok "containers removidos"
  else
    skip "nenhum container"
  fi
  docker volume prune -af >/dev/null
  docker network prune -f >/dev/null
  ok "volumes e redes limpos (imagens mantidas)"
else
  skip "docker nao instalado ou parado"
fi

# --------------------------------------------------------- Nivel 2
if [[ $TOTAL -eq 1 ]]; then
  log "3. Removendo Docker"
  systemctl disable --now docker docker.socket containerd 2>/dev/null || true
  dnf -y remove docker-ce docker-ce-cli containerd.io \
    docker-buildx-plugin docker-compose-plugin 2>/dev/null || true
  # /var/lib/docker e /var/lib/containerd ficam: guardam as imagens.
  rm -rf /etc/docker
  rm -f /etc/yum.repos.d/docker-ce.repo
  ok "docker removido (imagens preservadas em /var/lib/docker)"

  log "4. Removendo kind e kubectl"
  rm -f /usr/local/bin/kind /usr/local/bin/kubectl
  ok "binarios removidos"

  log "5. Removendo ~/.kube e ajuste de inotify"
  rm -rf /root/.kube
  for home in /home/*; do
    [[ -d "$home/.kube" ]] && rm -rf "$home/.kube" && ok "removido $home/.kube"
  done
  rm -f /etc/sysctl.d/99-kind.conf
  sysctl --system >/dev/null 2>&1 || true
  ok "inotify volta ao padrao no proximo boot"
fi

log "Concluido"
if [[ $TOTAL -eq 1 ]]; then
  echo "Para recriar tudo: ./prepara-lab-kind.sh"
else
  echo "Para recriar o cluster: kind create cluster --name meucluster --config kind-config.yaml"
fi

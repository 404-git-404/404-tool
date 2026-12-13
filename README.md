```bash
command -v curl >/dev/null || { apt-get update && apt-get install -y curl ca-certificates; } && cd "$(mktemp -d)" && B=https://github.com/404-git-404/404-tool/releases/latest/download && curl -fsSLO "$B/debian-init.sh" && curl -fsSLO "$B/SHA256SUMS" && grep '  debian-init\.sh$' SHA256SUMS | sha256sum -c - && bash debian-init.sh
```

```sh
cd "$(mktemp -d)" && B=https://github.com/404-git-404/404-tool/releases/latest/download && wget -qO alpine-init.sh "$B/alpine-init.sh" && wget -qO SHA256SUMS "$B/SHA256SUMS" && grep '  alpine-init\.sh$' SHA256SUMS | sha256sum -c - && sh alpine-init.sh
```

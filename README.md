# `playwright-assets`

Repositório **standalone**: provisiona uma versão **fixa** de Playwright + Chromium + assets para uso com source e binário compilado, **Linux + Windows**. Não depende de código, cache ou configuração de outro projeto.

- Nada baixa ou executa por si só. Os scripts só fazem download quando chamados explicitamente.
- `.env`, token, secret, key, certificado e cache **não são versionados**.
- Não usa browser/perfil do sistema. `Playwright` usa cache próprio; scraper deve usar `user-data-dir` temporário.
- **Não `@latest`. Não auto-upgrade.**
- `X-Security-Probe` é header, não segredo.
- **Sem spoof/UA aleatório. Sem Qt. Sem Selenium. Sem `undetected-chromedriver`. Sem bypass.**
- HTTPS obrigatório; checksum/assinatura; anti path-traversal; cleanup; permissões; erros.
- `playwright-go v0.6100.0 mxschmitt`; `go mod verify`; `go.sum` pinado; `CGO_ENABLED=0`.
- **Não `channel=chrome/chromium`. Não `chromedriver`. Não browser sistema. Não perfil real. `ExecutablePath` próprio. `user-data-dir` temp.**
- `provision playwright.Install` antes do scraper; não em background; não `@latest`; não `playwright.Install()` escondido no main.

## Versões pinadas

```text
github.com/mxschmitt/playwright-go  v0.6100.0
Playwright                          1.61.1
playwright-core                     1.61.1
Node.js                             24.18.0 (pinado pelo playwright-go v0.6100.0); node / node.exe
Browser                             chromium
Chromium                            v1228
Chrome for Testing                  149.0.7827.55
chromium-headless-shell             v1228
FFmpeg                              ffmpeg-1011
```

`playwright-go v0.6100.0` usa **`playwright-core` npm `1.61.1` + Node.js**. A versão pinada em `VERSION`, `playwright.lock` e `SHA256SUMS` deve ser mantida em sincronia. `v0.5200.0` tentava CDN Playwright removido; **não usar**.

## Estrutura

```text
playwright-assets/
├── README.md
├── VERSION                         # 1.61.1
├── playwright.lock                 # versões, artifacts, fontes, cache
├── SHA256SUMS                      # checksums reais; nao inventar
├── SHA256SUMS.sig                  # opcional; assinatura
├── .gitignore                      # `.env`,`*.key`,`*.pem`,`secrets/`,`token`,...; nao versionar cache
├── scripts/
│   ├── provision.sh                # Linux/macOS; cache; download se necessario; verifica checksum; cleanup; anti path-traversal
│   ├── provision.ps1               # Windows; cache; download se necessario; verifica checksum; cleanup; anti path-traversal
│   ├── download-playwright-core.sh # `playwright-core-1.61.1.tgz`
│   ├── download-node.sh            # Node 24.18.0 pinado; Linux/Windows; amd64/arm64
│   └── download-browser.sh         # chromium-1228; chromium-headless-shell; ffmpeg; layout Playwright
└── artifacts/                      # opcional; artefatos fixos versionados/LFS/mirror; sem token; sem cache mutavel
    ├── playwright-core-1.61.1.tgz
    ├── node/...
    └── browsers/...
```

`SHA256SUMS.sig` é opcional e não é criado aqui. `artifacts/` é opcional; este repo não versiona binários grandes por padrão. `SHA256SUMS` lista checksums reais dos artifacts remotos e, quando `artifacts/` existe, dos artifacts locais usados pela provisão. `SHA256SUMS` não deve ser usado para segredos.

## Artefatos compatíveis `playwright-go v0.6100.0`

```text
# driver
{PLAYWRIGHT_GO_NPM_REGISTRY}/playwright-core/-/playwright-core-1.61.1.tgz

# Node.js
{NODE_MIRROR}/v24.18.0/node-v24.18.0-<suffix>.tar.gz|zip
node-v24.18.0-linux-x64.tar.gz
node-v24.18.0-linux-arm64.tar.gz
node-v24.18.0-win-x64.zip
# suffixes conhecidos: win32_x64, linux, linux-arm64, mac, mac-arm64; Windows `.exe`

# browsers Playwright; `PLAYWRIGHT_DOWNLOAD_HOST`; preservar layout esperado pelo Playwright CLI
chromium-1228/linux64/chrome-linux64.zip
chromium-1228/win64/chrome-win64.zip       # nome real no Playwright 1.61.1
chromium_headless_shell-1228/linux64/chrome-headless-shell-linux64.zip
chromium_headless_shell-1228/win64/chrome-headless-shell-win64.zip
ffmpeg-1011/ffmpeg-linux.zip
ffmpeg-1011/ffmpeg-win64.zip             # nome exato deve casar com Playwright; nao inventar

# driver pronto; `PLAYWRIGHT_CLI_PATH`; `PLAYWRIGHT_NODEJS_PATH`; `PLAYWRIGHT_DRIVER_PATH`
package/cli.js
node / node.exe
```

Provisionamento completo neste repo é **Linux x64 + Windows x64**. `download-node.sh` aceita `amd64`/`arm64` para Node em Linux, mas o conjunto de browsers pinado listado acima é `linux64`/`win64`. Playwright-go reconhece `win32_x64`, `linux`, `linux-arm64`, `mac`, `mac-arm64`, mas cache completo deve ser validado no SO alvo. `cross-build` não provisiona cache do outro SO.

## Saída `PLAYWRIGHT_ASSETS_HOME`

```text
PLAYWRIGHT_ASSETS_HOME/                 # cache proprio; NAO versionado; por SO; nao perfil real; nao browser sistema
├── ms-playwright-go/
│   └── 1.61.1/
│       ├── package/cli.js
│       ├── node                        # Linux
│       └── node.exe                    # Windows
└── ms-playwright/
    ├── chromium-1228/
    ├── chromium_headless_shell-1228/
    ├── ffmpeg-1011/
    └── .links/
```

Sem `PLAYWRIGHT_ASSETS_HOME`, usa-se cache próprio (`$XDG_CACHE_HOME/playwright-assets` ou `~/.cache/playwright-assets` no Linux; `%LOCALAPPDATA%\playwright-assets` no Windows). Não aponte para cache global de browser do sistema.

## Uso

### Linux/macOS

```bash
export PLAYWRIGHT_ASSETS_HOME="$PWD/.playwright-assets-home"   # cache próprio; nao versionado
export PLAYWRIGHT_ASSETS_PROVISION=                            # vazio = pode baixar se necessario

./scripts/provision.sh

# offline; cache completo; nenhum download
PLAYWRIGHT_ASSETS_PROVISION=off ./scripts/provision.sh
```

### Windows PowerShell

```powershell
$env:PLAYWRIGHT_ASSETS_HOME = "$PWD\.playwright-assets-home"
$env:PLAYWRIGHT_ASSETS_PROVISION = ""

.\scripts\provision.ps1

# offline; cache completo; nenhum download
$env:PLAYWRIGHT_ASSETS_PROVISION = "off"
.\scripts\provision.ps1
```

Scripts individuais:

```bash
./scripts/download-playwright-core.sh "$PLAYWRIGHT_ASSETS_HOME/ms-playwright-go/1.61.1"
./scripts/download-node.sh linux amd64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright-go/1.61.1"
./scripts/download-node.sh linux arm64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright-go/1.61.1"
./scripts/download-node.sh windows amd64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright-go/1.61.1"
./scripts/download-browser.sh chromium linux64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
./scripts/download-browser.sh chromium win64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
./scripts/download-browser.sh chromium-headless-shell linux64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
./scripts/download-browser.sh chromium-headless-shell win64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
./scripts/download-browser.sh ffmpeg linux64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
./scripts/download-browser.sh ffmpeg win64 "$PLAYWRIGHT_ASSETS_HOME/ms-playwright"
```

## Configuração standalone

Este repositório não depende de código ou cache de outro projeto. Configure apenas cache, provisão e fontes próprias; não versione tokens.

```env
PLAYWRIGHT_ASSETS_HOME=<cache-próprio>
PLAYWRIGHT_ASSETS_PROVISION=

# fonte fixa pública ou private via proxy/secret; sem token versionado
PLAYWRIGHT_GO_NPM_REGISTRY=https://<host>/<playwright-assets>/<versao>
NODE_MIRROR=https://<host>/<node-mirror-fixo>
PLAYWRIGHT_DOWNLOAD_HOST=https://<host>/<playwright-assets>/<versao>
PLAYWRIGHT_CLI_PATH=
PLAYWRIGHT_NODEJS_PATH=
PLAYWRIGHT_DRIVER_PATH=
PLAYWRIGHT_BROWSERS_PATH=
```

Quando `PLAYWRIGHT_ASSETS_PROVISION=off`, não há download; o cache completo deve existir no `PLAYWRIGHT_ASSETS_HOME` ou nos caminhos `PLAYWRIGHT_*`. Offline exige cache completo. `cross-build` não provisiona cache do outro SO. Execute `provision` antes de usar Playwright; não em background; não `@latest`; não esconda `playwright.Install()` no main.

## Requisitos

- `playwright-go v0.6100.0 mxschmitt`.
- Playwright `1.61.1`; `playwright-core 1.61.1`; Node `24.18.0`; `chromium-1228`; `Chrome for Testing 149.0.7827.55`; `chromium-headless-shell`; `ffmpeg-1011`.
- Layout compatível; **HTTPS**; **checksum/assinatura**; anti path-traversal; cleanup; permissões; erros; **não `@latest`**.
- `SHA256SUMS` real; **não inventar checksum**.
- **Public repo** sem segredo **ou private** com token env/secret manager/proxy HTTPS; **não versionar token**; **não logar**.
- `playwright-go v0.6100.0` `http.Get`, sem header auth próprio aqui; private puro pode exigir proxy autenticado/downloader próprio. Token não em URL/log. URLs com userinfo são rejeitadas.
- Cache próprio; não browser sistema; não `channel=chrome/chromium`; não `chromedriver`; não perfil real; `ExecutablePath` próprio; `user-data-dir` temp.
- `PLAYWRIGHT_ASSETS_PROVISION=off`; `PLAYWRIGHT_ASSETS_HOME`; `PLAYWRIGHT_*`.
- **Sem segredos.**

## Checksums

`SHA256SUMS` usa formato `sha256sum`:

```text
<sha256>  artifacts/<caminho-do-artifact>
```

As chaves em `SHA256SUMS` são checksums reais calculados dos bytes baixados das fontes pinadas. `artifacts/` é opcional; quando um artifact local existe, ele tem precedência sobre download e também é verificado contra `SHA256SUMS`. O script baixa para diretório temporário, verifica `SHA256`, rejeita path traversal, faz cleanup e só então instala no cache. Nada é executado durante o download; `cli.js`, Node e browsers só rodam quando Playwright é invocado depois da provisão.

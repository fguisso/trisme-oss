# Desenvolvimento do Trisme

## Testes

Rode `flutter analyze` e `flutter test --exclude-tags=golden` em Linux. No macOS, `flutter test` inclui os goldens, que comparam imagens geradas com conversas e dados fictícios. A comparação local exige imagens idênticas. O CI do macOS permite até 0,3% de pixels diferentes para acomodar diferenças de renderização do runner. O workflow também compila o APK Android e o app iOS para simulador.

Os testes Flutter podem abrir conexões em loopback para simular o Hermes. Use hosts reservados como `hermes.example` nos exemplos e prefira dados sintéticos para mensagens, anexos e credenciais de fixture.

## Contrato do servidor

O cliente foi validado contra o dashboard do Hermes 0.22.x e seu WebSocket legado. IDs do histórico e de execução podem diferir. Sessões externas permanecem em leitura; controles de envio e execução são restritos às sessões próprias autorizadas.

Envios têm identidade local persistida antes da rede. Uma tentativa sem confirmação não é reenviada automaticamente. A reconciliação depende de evidência do servidor para evitar duplicações. Recursos canônicos adicionais têm cobertura isolada; compatibilidade com outras versões do servidor precisa ser conferida.

Para atividade ao vivo, o Hermes deve emitir eventos de ferramentas e, quando disponível, raciocínio. O app segue as preferências de exibição do perfil. Comandos aparecem ao iniciar a ferramenta; resultados aparecem quando ela conclui. Isso não implica streaming de cada byte de stdout nem disponibilidade de raciocínio textual em todo modelo.

Durante uma queda de WebSocket, o indicador e as etapas recebidas ficam visíveis enquanto o app retoma a conversa. O estado do turno é reconciliado com `session.resume`, sem reenviar o prompt.

## Visualize e sugestões no compositor

Digite `/visualize um gráfico da receita` para pedir uma visualização. O Trisme acrescenta ao envio as instruções de renderização e de retorno de valores. O rascunho e o balão da mensagem exibem o pedido original. `/visualize` também aparece nas sugestões de comandos.

Uma resposta do agente pode incluir `::preview{file="relatorio.html"}` em uma linha própria, seguindo o formato do Hermes Desktop, ou um bloco cercado com a linguagem `visualize` contendo HTML ou SVG. O bloco renderiza automaticamente dentro da mensagem e prévias longas podem ser expandidas no próprio chat. Arquivos `.html`, `.htm` e `.svg` carregam ao tocar no cartão. Caminhos relativos usam o diretório da conversa no Hermes e são lidos pela API autenticada `GET /api/fs/read-text`. Use até 512 KB por visualização, com estilos, scripts e imagens incorporados. A WebView roda o documento em um iframe isolado, com recursos externos bloqueados. [Prévia do Hermes Desktop](https://github.com/NousResearch/hermes-agent/pull/97829)

Para coletar valores, inicie o HTML com um comentário `trisme-form`. Por padrão, o Flutter desenha os campos de texto e número. Com `"source":"html"`, marque cada controle do HTML com `data-trisme-field="id_do_campo"` e emita um evento `input` ou `change` após alterações por script. Ao tocar em **Revisar dados para enviar**, o app lê os campos declarados, valida comprimentos e limites numéricos e mostra os valores em uma confirmação nativa. **Enviar ao Hermes** envia o identificador e os valores à conversa de origem.

O iframe entrega a altura e, em formulários com `source: html`, os valores dos campos à página externa. O Flutter lê esses dados na página externa por meio da WebView. No Android, a WebView bloqueia a rede e o acesso a arquivos locais e provedores de conteúdo.

```html
<!-- trisme-form
{"id":"orcamento","fields":[
  {"id":"valor","label":"Orçamento","type":"number","value":1000,"min":0,"max":5000},
  {"id":"cenario","label":"Cenário","type":"text","value":"Base"}
]}
-->
<h1>Simulação de orçamento</h1>
```

Use títulos, botões, filtros, tabelas e `details` semânticos para herdar os estilos do Trisme. Use `trisme-grid` e `trisme-stat` para métricas e `trisme-panel` para agrupar conteúdo. `trisme-stack`, `trisme-row` e `trisme-scroll` ajustam o layout para telas estreitas. Botões com `role="tab"` e `aria-selected` usam o destaque do tema para a aba ativa.

Use `--card`, `--surface-muted` e `--surface-raised` para superfícies, com `--foreground` para texto principal e `--muted-foreground` para conteúdo auxiliar. Confira ambos os temas com uma largura de 320 px. Em gráficos e desenhos SVG, use `viewBox`, `currentColor` para rótulos e `--chart-1` a `--chart-4` para as séries. `--chart-grid` usa a cor dos contornos do tema. Use abreviações como Jan, Fev e Mar nos eixos e barras, com nomes completos nos detalhes e rótulos acessíveis.

O Trisme atualiza o tema da visualização aberta no próprio iframe e mantém os filtros e as seleções. Gráficos em canvas podem ouvir `trisme-theme-change` para reaplicar as cores sem reiniciar o estado.

Digite `/` para filtrar o catálogo do Hermes ou `$` para filtrar as skills habilitadas no perfil. Os atalhos funcionam no início do rascunho e depois de espaços ou quebras de linha. Digitar um espaço após o caractere ou a busca fecha as sugestões e mantém o que foi digitado. O app consulta `commands.catalog` para comandos e usa `complete.slash` quando o catálogo não está disponível. Escolher uma sugestão preenche o rascunho e o envio continua manual. [Referência de comandos do Hermes](https://hermes-agent.nousresearch.com/docs/reference/slash-commands)

## Transporte e dados locais

HTTP exige consentimento para a origem exata (esquema, host e porta), persistido na conexão. HTTPS continua validando certificados; REST e WebSocket não seguem redirects com credenciais. Cookies `Secure` não são enviados por HTTP e o armazenamento de autenticação separa origens. A UI mantém a indicação de conexão sem criptografia.

Hosts definidos em tempo de execução impedem uma lista nativa fixa de exceções por domínio. Android release permite cleartext no manifesto; iOS permite cargas HTTP em ATS. O gateway Dart mantém a validação e o consentimento por origem antes da autenticação. Não existe fallback de HTTPS para HTTP. Uma VPN pode não criptografar todos os trechos.

No iOS, preferências sensíveis usam arquivo em Application Support, junto com anexos e gravações. O app confirma a marcação do diretório para exclusão de backup antes de iniciar Dart; falha interrompe a inicialização. Cookies usam Keychain com acessibilidade restrita ao aparelho. A marcação é a política de exclusão disponibilizada pela Apple, que a descreve como orientação ao sistema, sem garantia absoluta sobre backups/restaurações: [documentação da Apple](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup).

A gravação mantém a identidade da conversa original. Parar transcreve uma vez; sucesso acrescenta o texto ao rascunho e limpa o WAV. Cancelamento descarta sem upload. Interrupção, limite de dois minutos ou falha de STT preservam áudio recuperável, com reprodução, nova tentativa e descarte. Nenhuma dessas ações envia mensagem ao agente.

## Dependências e arte

Execute `python3 tool/dependency_inventory.py` após `flutter pub get` para atualizar [o inventário](dependencies.json). O inventário é um auxílio para revisão. Os textos originais das licenças acompanham os respectivos pacotes.

Edite `assets/brand/hermes-symbol.svg` e execute `python3 tool/generate_brand_assets.py` para regenerar os vetores do Android. Os recursos de iOS ficam em `ios/Runner/Assets.xcassets`.

## Publicação Android

O workflow `Release Android` é acionado quando uma tag `vMAJOR.MINOR.PATCH` chega ao GitHub. A versão em `pubspec.yaml` deve corresponder à tag e ao build number calculado por `MAJOR * 1000000 + MINOR * 1000 + PATCH`. O valor padrão de `lib/app_version.dart` acompanha a versão para builds locais.

Configure os secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` e `ANDROID_KEY_ALIAS` no ambiente `android-release` do GitHub Actions. A senha do keystore deve ser igual à senha da chave. Use a mesma chave para assinar atualizações.

Para iniciar o workflow com uma tag publicada anteriormente, execute a partir de `main`.

```sh
gh workflow run release-android.yml --ref main -f tag=v1.0.0
```

O workflow compila o commit da tag, verifica a assinatura e a versão do APK e anexa `trisme-<versão>.apk` à GitHub Release da mesma tag. A página da versão oferece o código-fonte correspondente.

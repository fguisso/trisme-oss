<p align="center">
  <img src="assets/brand/hermes-app-icon-preview.png" width="112" alt="Ícone do Trisme">
</p>

# Trisme

Trisme é um cliente Flutter para conversar com o seu Hermes Agent no Android e no iOS. O projeto é independente da Nous Research. [Hermes Agent](https://github.com/NousResearch/hermes-agent)

- Respostas em streaming, histórico paginado, fila de mensagens e atividade em tempo real.
- Sugestões de comandos com `/` e de skills do perfil com `$`.
- Visualize no chat com `/visualize`. Mostra gráficos, diagramas, tabelas e formulários. Você pode revisar os dados editados e enviá-los à conversa de origem.
- Anexos, rascunhos, Markdown, gravação de voz e transcrição pelo Hermes.
- Gerenciamento de perfis, skills, modelos, agendamentos e canais conforme os recursos da sua instância.

Baixe o APK assinado na página de versões. [GitHub Releases](https://github.com/fguisso/trisme-oss/releases)

## Conexão

Tenha uma instância do Hermes com dashboard e API acessíveis pelo seu aparelho. Abra **Conectar ao Hermes** e informe a URL, usuário, senha e perfil. Use HTTPS com certificado válido. Para HTTP, o app pede confirmação para a origem informada. Abra ou crie uma conversa após conectar.

## Privacidade

O Trisme usa o armazenamento seguro do aparelho para cookies da sessão. A senha não é persistida. O histórico permanece no Hermes. O app salva rascunhos, arquivos selecionados e o estado necessário ao envio no aparelho. O backup Android fica desativado. No iOS, os arquivos locais do app ficam marcados para exclusão do backup.

Os anexos seguem junto com a mensagem. Ao concluir uma gravação, o app envia o áudio ao Hermes para transcrição e coloca o texto no rascunho para revisão. O app conecta diretamente ao seu servidor. [Detalhes da arquitetura e do Visualize](docs/DEVELOPMENT.md)

## Desenvolvimento

Use Flutter 3.47.9 e JDK 17. A configuração do [mise](https://mise.jdx.dev) fixa essas versões. Para Android, instale o Android SDK 36. Para iOS, use macOS com Xcode.

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test --exclude-tags=golden
flutter devices
flutter run -d ID_DO_DISPOSITIVO
```

Gere um APK com `flutter build apk --release`. O arquivo fica em `build/app/outputs/flutter-apk/app-release.apk`. Um checkout limpo usa a chave local de debug. Para distribuir atualizações com a mesma assinatura, configure sua chave de release em `android/key.properties` fora do Git. Para testar no simulador iOS, use `flutter build ios --simulator --debug`.

## Contribuições e licença

Envie issues com a versão do app e do Hermes e passos para reproduzir o problema. Use exemplos fictícios e limpe logs, anexos e capturas antes de compartilhá-los. Em pull requests, descreva a mudança e quais verificações executou. [Notas de desenvolvimento](docs/DEVELOPMENT.md)

O Trisme usa a GNU General Public License v3.0 (`GPL-3.0-only`). Os componentes de terceiros mantêm suas licenças. [Licença](LICENSE) · [Autoria e avisos de terceiros](NOTICE.md)

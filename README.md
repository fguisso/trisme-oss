<p align="center">
  <img src="assets/brand/hermes-app-icon-preview.png" width="112" alt="Trisme icon">
</p>

# Trisme

Trisme is a Flutter client for chatting with your Hermes Agent on Android and iOS. It is an independent project with no affiliation to Nous Research. [Hermes Agent](https://github.com/NousResearch/hermes-agent)

- Streaming responses, paginated conversation history, a message queue, and live activity.
- Command suggestions with `/` and profile skill suggestions with `$`.
- In-chat charts, diagrams, tables, and forms with `/visualize`. Review your edits and send them back to the original conversation.
- Attachments, drafts, Markdown, voice recording, and transcription through Hermes.
- Management of profiles, skills, models, schedules, and channels, depending on what your Hermes instance supports.

Download the signed Android APK from the releases page. [GitHub Releases](https://github.com/fguisso/trisme-oss/releases)

## Screenshots

<details>
<summary>View screenshots</summary>

These Android screenshots use fictional data from an offline demo.

| Conversation | Visualize | Skill suggestions |
| :---: | :---: | :---: |
| <img src="docs/media/conversation.png" width="220" alt="A conversation with a half-day museum itinerary"> | <img src="docs/media/visualize.png" width="220" alt="An in-chat chart of fictional monthly museum visits in the dark theme"> | <img src="docs/media/skill-suggestions.png" width="220" alt="Suggested skills at the start of a new conversation"> |

| Composer settings | Reasoning | Conversation sidebar |
| :---: | :---: | :---: |
| <img src="docs/media/composer-settings.png" width="220" alt="The model and reasoning effort controls opened from the message composer"> | <img src="docs/media/reasoning.png" width="220" alt="The expanded reasoning text under a completed activity in the museum conversation"> | <img src="docs/media/conversation-sidebar.png" width="220" alt="The sidebar with a fictional recent conversation and shortcuts to Skills and Crons"> |

</details>

## Connecting to Hermes

Make sure your device can reach your Hermes dashboard and API. Tap **Connect to Hermes** (**Conectar ao Hermes**) and enter the URL, username, password, and profile. Use HTTPS with a valid certificate. For HTTP, the app asks for confirmation for the specified origin. Once connected, open or start a conversation.

## Privacy

Trisme stores session cookies in the device's secure storage and keeps passwords out of persistent storage. Your conversation history stays on Hermes. The app stores drafts, selected files, and the state needed to send messages on your device. Android backup is disabled. On iOS, Trisme marks its local files for exclusion from backups.

Attachments are uploaded with your message. When you finish a recording, the app sends the audio to Hermes for transcription and adds the text to your draft for review. The app connects directly to your server. [Architecture and Visualize details](docs/DEVELOPMENT.md)

## Development

Use Flutter 3.47.9 and JDK 17. The project pins these versions in its mise configuration. Install Android SDK 36 for Android development. Use macOS with Xcode for iOS. [mise documentation](https://mise.jdx.dev)

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test --exclude-tags=golden
flutter devices
flutter run -d DEVICE_ID
```

Run `flutter build apk --release` to generate an APK at `build/app/outputs/flutter-apk/app-release.apk`. A fresh checkout uses your local debug key. To distribute updates with a consistent signature, configure your release key in `android/key.properties` and keep the file out of Git. For the iOS simulator, run `flutter build ios --simulator --debug`.

## Contributing and licensing

Include the Trisme and Hermes versions and steps to reproduce the problem when filing an issue. Use fictional examples and remove sensitive details from logs, attachments, and screenshots before sharing them. In pull requests, describe the change and the checks you ran. [Development guide](docs/DEVELOPMENT.md)

Trisme is licensed under the GNU General Public License v3.0 (`GPL-3.0-only`). Third-party components retain their own licenses. [License](LICENSE) · [Credits and third-party notices](NOTICE.md)

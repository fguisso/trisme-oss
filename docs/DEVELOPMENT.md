# Trisme development

## Testing

On Linux, run `flutter analyze` and `flutter test --exclude-tags=golden`. On macOS, `flutter test` includes golden tests that render fictional conversations and data. Local comparisons require identical images. The macOS CI runner allows up to 0.3% of pixels to differ to account for rendering differences. CI also builds the Android APK and the iOS simulator app.

Flutter tests may open loopback connections to simulate Hermes. Use reserved hosts such as `hermes.example` in examples and synthetic data for messages, attachments, and fixture credentials.

## Server contract

Trisme was tested against the Hermes 0.22.x dashboard and its legacy WebSocket. History IDs and execution IDs may differ. External sessions are read-only. Sending messages and controlling execution require authorization to use a session you own.

The app stores a local identifier before sending each message. If a send attempt lacks confirmation, the app waits for evidence from the server to reconcile it and avoid duplicate messages. Additional canonical protocol features have isolated test coverage. Verify compatibility when targeting other server versions.

Live activity requires tool events and, when available, reasoning events from Hermes. The app follows the profile's display preferences. Commands appear when a tool starts, and results appear when it finishes. Reasoning text depends on the model. Tool events report progress at these boundaries.

If the WebSocket disconnects, the activity indicator and steps already received stay visible while the app resumes the conversation. The app uses `session.resume` to reconcile the turn without resending the prompt.

## Visualize and composer suggestions

Type `/visualize a revenue chart` to request a visualization. Trisme adds rendering and value submission instructions when it sends the message. The draft and message bubble show the original request. `/visualize` also appears in command suggestions.

An agent reply can include `::preview{file="report.html"}` on its own line using the Hermes Desktop format, or a fenced `visualize` block containing HTML or SVG. Blocks render inside the message, and long previews can be expanded in the chat. Tap a file card to load an `.html`, `.htm`, or `.svg` file. Relative paths resolve against the conversation directory in Hermes. Trisme reads files through the authenticated `GET /api/fs/read-text` endpoint. Keep each visualization within 512 KB and embed its styles, scripts, and images. The WebView renders the document in an isolated iframe and blocks external resources. [Hermes Desktop previews](https://github.com/NousResearch/hermes-agent/pull/97829)

To collect values, start the HTML with a `trisme-form` comment. Flutter renders text and numeric fields by default. With `"source":"html"`, mark each HTML control with `data-trisme-field="field_id"` and dispatch an `input` or `change` event after programmatic updates. When the user taps **Review data before sending** (**Revisar dados para enviar**), the app reads the declared fields, validates text lengths and numeric bounds, and shows the values in a native confirmation dialog. **Send to Hermes** (**Enviar ao Hermes**) sends the form ID and values to the original conversation.

The iframe reports its height to the parent page. For HTML-sourced forms, it also reports field values. Flutter reads this data through the WebView. On Android, the WebView blocks network access, local files, and content providers.

```html
<!-- trisme-form
{"id":"budget","fields":[
  {"id":"amount","label":"Budget","type":"number","value":1000,"min":0,"max":5000},
  {"id":"scenario","label":"Scenario","type":"text","value":"Base"}
]}
-->
<h1>Budget simulation</h1>
```

Use semantic headings, buttons, filters, tables, and `details` elements to inherit Trisme's styles. Use `trisme-grid` and `trisme-stat` for metrics, and `trisme-panel` to group content. Use `trisme-stack`, `trisme-row`, and `trisme-scroll` to adapt the layout to narrow screens. Buttons with `role="tab"` and `aria-selected` use the theme's accent color for the active tab.

Use `--card`, `--surface-muted`, and `--surface-raised` for surfaces, `--foreground` for primary text, and `--muted-foreground` for secondary text. Check both themes at 320 px wide. For charts and SVG diagrams, use `viewBox`, `currentColor` for labels, and `--chart-1` through `--chart-4` for data series. `--chart-grid` uses the theme's border color. Use abbreviations such as Jan, Feb, and Mar on axes and bars, with full month names in details and accessible labels.

Trisme updates the theme inside the open iframe and preserves filters and selections. Canvas charts can listen for `trisme-theme-change` to apply the new colors while preserving their state.

Type `/` to filter the Hermes command catalog or `$` to filter skills enabled for the profile. These shortcuts work at the start of a draft and after spaces or line breaks. Typing a space after the shortcut character or query dismisses suggestions and keeps the draft text. The app calls `commands.catalog` and falls back to `complete.slash` when the catalog is unavailable. Selecting a suggestion fills in the draft. Send it when ready. [Hermes command reference](https://hermes-agent.nousresearch.com/docs/reference/slash-commands)

## Transport and local data

HTTP requires consent for the exact origin (scheme, host, and port). Trisme saves that choice with the connection settings and continues to show that the connection is unencrypted. HTTPS validates certificates, and the REST and WebSocket clients reject redirects on authenticated requests. HTTP requests exclude `Secure` cookies, and authentication storage is isolated by origin.

Users configure hosts at runtime. The Android release manifest permits cleartext traffic, and the iOS App Transport Security (ATS) configuration permits HTTP loads. The Dart gateway validates the origin and checks consent before authentication. The gateway keeps the configured protocol. A VPN may cover only part of the connection.

On iOS, sensitive preferences are stored in Application Support alongside attachments and recordings. Before starting Dart, the app verifies that the directory is marked for exclusion from backups. If the check fails, startup stops. Cookies use device-only Keychain storage. Apple treats backup exclusion as guidance to the system, so its effect can vary across backups and restores. [Apple backup guidance](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup)

A recording stays associated with the conversation where it started. Stopping starts one transcription attempt. On success, the app adds the text to the draft and removes the WAV file. Canceling discards the recording locally. If recording is interrupted, reaches the two-minute limit, or fails during transcription, the app keeps the audio so the user can play it, retry transcription, or discard it. Sending a chat message remains a separate action.

## Dependencies and artwork

Run `python3 tool/dependency_inventory.py` after `flutter pub get` to update the inventory for dependency review. The original license texts ship with their packages. [Dependency inventory](dependencies.json)

Edit `assets/brand/hermes-symbol.svg` and run `python3 tool/generate_brand_assets.py` to regenerate the Android vectors. The iOS resources are in `ios/Runner/Assets.xcassets`.

## Android releases

Pushing a `vMAJOR.MINOR.PATCH` tag to GitHub starts the `Release Android` workflow. The version in `pubspec.yaml` must match the tag and the build number calculated as `MAJOR * 1000000 + MINOR * 1000 + PATCH`. The default in `lib/app_version.dart` tracks the version for local builds.

Set the `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, and `ANDROID_KEY_ALIAS` secrets in the `android-release` GitHub Actions environment. The keystore and key must use the same password. Use the same signing key for updates.

To start the workflow for an existing tag, select `main` as the workflow ref.

```sh
gh workflow run release-android.yml --ref main -f tag=v1.0.0
```

The workflow builds the tagged commit, verifies the APK signature and version, and attaches `trisme-<version>.apk` to the GitHub release for that tag. The release page also provides the corresponding source code.

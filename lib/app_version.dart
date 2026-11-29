// Used by the gateway descriptor and license dialog. Release builds inject
// APP_VERSION; local builds report the default, kept in sync with pubspec.yaml.
const appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '1.0.0',
);

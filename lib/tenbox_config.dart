/// TenBox backend settings.
///
/// The base address defaults to staging. For production, run with:
/// ```sh
/// flutter run --dart-define=TENBOX_API_BASE_URL=https://api.tenbox.app/api/v1
/// ```
class TenBoxConfig {
  static const stagingBaseUrl = 'https://api-staging.tenbox.app/api/v1';
  static const productionBaseUrl = 'https://api.tenbox.app/api/v1';

  static const baseUrl = String.fromEnvironment(
    'TENBOX_API_BASE_URL',
    defaultValue: stagingBaseUrl,
  );

  /// DEV ONLY: lets you test uploads before the app has a login screen.
  /// Pass your own login token with --dart-define=TENBOX_DEV_TOKEN=...
  /// Never set this in a release build; real builds must take the token
  /// from the user's sign-in.
  static const devLoginToken = String.fromEnvironment('TENBOX_DEV_TOKEN');
}

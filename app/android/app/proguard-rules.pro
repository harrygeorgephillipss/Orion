# Release builds are shrunk with R8. Keep the Google Play services bridge that
# Credential Manager loads by reflection, or passkey sign-in fails at runtime
# with "no provider dependencies found". (Rule from the Android Credential
# Manager documentation.)
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** {
  *;
}

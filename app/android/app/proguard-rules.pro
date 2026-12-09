# Release builds are shrunk with R8. Keep the Google Play services bridge that
# Credential Manager loads by reflection, or passkey sign-in fails at runtime
# with "no provider dependencies found". (Rule from the Android Credential
# Manager documentation.)
-if class androidx.credentials.CredentialManager
-keep class androidx.credentials.playservices.** {
  *;
}

# flutter_local_notifications keeps notification settings with Gson, which
# needs generic signatures at runtime. (Rules from the plugin's README.)
-keepattributes Signature
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }

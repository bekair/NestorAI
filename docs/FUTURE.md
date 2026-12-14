# Future work

## WeatherKit (after the Apple Developer Program is renewed)

The membership expired on 2026-10-28, so WeatherKit is not available and weather
comes from Open-Meteo (`Sources/Services/WeatherProvider.swift`). Once the
membership is renewed, switch to Apple WeatherKit:

1. In developer.apple.com > Identifiers, open the app's App ID and enable
   **WeatherKit** on both the *Capabilities* and *App Services* tabs.
2. Restore the test build from commit `47ab1df` ("Add WeatherKit test build"):
   - `Config/NestorAI.entitlements` with `com.apple.developer.weatherkit`
   - `CODE_SIGN_ENTITLEMENTS` in `project.yml`
   - the ad-hoc `codesign --entitlements` step in `.github/workflows/build-ipa.yml`
     (unsigned builds otherwise lose entitlements before Sideloadly re-signs)
   - `WeatherProbe.swift` and the "WeatherKit test" card in Settings
3. Reinstall with Sideloadly, tap **Test**, and confirm it returns weather.
4. If it works, implement `WeatherProvider` on top of `WeatherService.shared`
   (same `WeatherSnapshot` output, so the Gemini prompt does not change).
5. Show Apple's required attribution (Weather logo + legal link) wherever weather
   data appears, and drop the Open-Meteo attribution.

Why: more accurate on-device data (exact location instead of rounded
coordinates), weather alerts, next-hour rain where available, and 500k free
calls/month with the membership.

# Aethel Academy for iOS (iPhone & iPad)

## Option 1: Install on Your iPhone Right Now (10 Seconds, No Xcode Needed)
1. Open **Safari** on your iPhone and go to **https://aethel-academy.onrender.com**
2. Tap the **Share** button (square with up arrow)
3. Tap **Add to Home Screen** → **Add**

It launches full-screen with its own App Icon, iOS bottom tab bar, safe-area layout, and automatic PostgreSQL account sync.

## Option 2: Run the Native SwiftUI App in Xcode
1. Install **Xcode** from the Mac App Store.
2. Double-click `AethelAcademy/AethelAcademy.xcodeproj`.
3. Select your Apple ID under **Signing & Capabilities** → **Team**.
4. Plug in your iPhone (or choose an iOS Simulator) and click **▶ Run**.

### Native iOS Features Included
- **Persistent Login & Progress:** `WKWebsiteDataStore.default()` keeps your 30-day session synced with Render PostgreSQL.
- **Cold-Start Splash & Progress Bar:** Smoothly handles Render waking up from sleep.
- **Native Pull-to-Refresh & Swipe Navigation:** Swipe left/right to navigate, pull down to refresh.
- **Native Haptic Feedback:** Subtle iOS haptics on tab switches, correct answers, and lesson completions.
- **Offline Retry Screen:** Clean reconnect screen if school Wi-Fi drops.

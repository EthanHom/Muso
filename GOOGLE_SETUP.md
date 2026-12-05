# Optional Google Sign-In & Two-Way YouTube Music Sync

Search, suggestions, charts, artist pages, and song radio use native YouTubeSDK and need no developer API key or backend. The old `YOUTUBE_GUEST_API_KEY` setting is no longer read by the app and may be removed from your local configuration.

To enable Google account sign-in (personalized Home, Liked Music, and two-way Like / Playlist synchronization):

1. In Google Cloud Console, select your project and open **Google Auth Platform → Branding**. Configure the app name and support email.
2. Open **Audience**. While the app is in Testing, add the exact Google email addresses you will use under **Test users**.
3. Open **Data Access → Add or remove scopes** and add:
   - `https://www.googleapis.com/auth/youtube` (required for two-way Like/Unlike and uploading playlists to YouTube Music)
   - Existing sessions granted `https://www.googleapis.com/auth/youtube.readonly` remain signed in for read-only Home/likes, and you can tap **Enable YouTube Write Sync** in Account Settings at any time to grant write access incrementally.
4. Open **Clients → Create client → iOS**. Use bundle ID `niwong.MusoStarter`. Keep your existing iOS client if already configured.
5. In Finder, open `Config` inside this project. If `Google.local.xcconfig` does not already exist, copy `Google.local.xcconfig.example` beside itself and rename the copy to `Google.local.xcconfig`. This file is ignored by Git.
6. Set `GOOGLE_CLIENT_ID` to your iOS client ID and `GOOGLE_REVERSED_CLIENT_ID` to its reversed callback scheme. Keep existing values if sign-in already works. Do not put credentials in the shared `Google.xcconfig`.
7. Rebuild. Sign in from Account, grant YouTube access, and refresh Home.

The GoogleSignIn SDK manages refresh tokens on-device. Muso passes only the refreshed short-lived Bearer token directly to YouTube Music (through YouTubeSDK) and the official YouTube Data API v3 (`https://www.googleapis.com/youtube/v3/...`) over HTTPS for authenticated account actions. It never copies browser cookies or stores raw OAuth credentials in Git. Signed-out catalog browsing, offline downloads, local files, EQ, and lyrics work without Google setup.

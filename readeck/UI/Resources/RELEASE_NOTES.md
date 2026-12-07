# Release Notes

Thanks for using the Readeck iOS app! Below are the release notes for each version.

**AppStore:** The App is now in the App Store! [Get it here](https://apps.apple.com/de/app/readeck/id6748764703) for all TestFlight users. If you wish a more stable Version, please download it from there. Or you can continue using TestFlight for the latest features.

## Version 3.3.1

### Summaries

- The summary card now says that it **runs on your device** and nothing leaves it

### Sharing

- **Send by Email is always available**: when your server can't send mail, or you're offline, it opens a draft with the title and link in your mail app

### Reader

- Articles with **long blank stretches open instantly** instead of hanging on "Loading article..." for many seconds, thanks to @lucassz
- Reader settings, color theme names and the word count line are now translated into German and Swedish

### Login

- Custom headers, e.g. for Cloudflare Access, are now also sent when loading your profile and refreshing the login, so the first sign-in behind Cloudflare Access works, thanks to @lucassz

## Version 3.3.0

### Summaries

- **Summaries run entirely on your device**, using Apple's on-device model. Nothing is sent to your Readeck server or anyone else
- Turn them off completely in Settings → Reader Settings → "Hide article summary"; this now also stops the model from preloading in the background

### Modern Reader

- **New progress styles:** a line, a ring around the Dynamic Island, a percent pill, or off
- The navigation bar **slides away while you read**
- The end of an article now counts as 100 percent
- **Reader settings** open from the article menu and are more compact, fonts get their own page with a preview

### Sharing

- The share button in the reader opens a **share sheet** with all options in one place
- **Share Readeck Link** creates a public link to the article on your server (Readeck 0.19 or newer)
- **Send by Email** has your server mail the article as HTML or EPUB, when the server has email set up
- **Share Original Link** and **Export as PDF** moved into the same sheet
- The Share Extension's **Cancel button** (and Escape key) closes it without sharing, handy when running the iOS app on a Mac

### Highlights

- **Tap a highlight to remove it**, in both readers
- **Shake to undo** a highlight you just made
- Removing a highlight in the Annotations list now also removes it from the open article, even offline
- A changed highlight shows up right away instead of after a while

### Offline

- **Saved articles open instantly**, the app no longer waits for the server first
- On a connection that hangs, the app **offers to go offline** after 10 seconds instead of spinning
- While offline it checks the server in the background and offers to go back online
- An article that is already shown stays on screen when a refresh fails

### Bookmark List

- The list keeps your filter after launch, and the archive no longer hides videos and photos
- **Every saved bookmark shows up**, including pages the server could not fetch
- Bookmarks without a title show the site name instead of an empty card
- Changing the filter while more items are loading no longer mixes in results from the old filter

### Language & Voices

- Added **Portuguese (pt-PT)**
- A voice you pick now also applies to other variants of the same language, e.g. your pt-PT voice is used for pt articles, your en-GB voice for en-US

### Bug Fixes & Stability

- Search is back at the bottom right on iOS 27
- Logging out now also signs the app out on your Readeck server
- Login on Readeck 0.22+ no longer silently falls back to password login when the first server check fails (e.g. during the "Local Network" prompt or over a slow VPN); you now get a clear error with retry
- Fixed text-to-speech progress after seeking

## Version 3.2.0

### Export as PDF

- **Save any article as a PDF** straight from the reader menu, in both readers
- Your reader font and line height carry over, your highlights stay visible, and the text size is tuned for paper
- Share or store the file from the system share sheet

### Modern Reader

- The reader switch moved out of the debug menu into Settings -> Reader Settings as a **"Modern Reader"** toggle
- The modern reader is the default on iOS 26 now
- A one time tip points the toggle out after updating, so the new look does not just happen to you

### Reader Improvements

- **Smoother scrolling:** hero images are decoded at the size they are actually drawn at, and scrolling no longer rebuilds the whole reader
- **Footnote and table of contents links work again** and jump inside the article instead of opening an empty browser tab
- A link only leaves the reader when its target makes sense, so a web page, an email address or a phone number, anything else is ignored
- Both readers run the same HTML cleanup now, so an article looks the same in either one
- **Short articles track reading progress again** and get marked as read when you reach the end

### Bug Fixes & Stability

- Filtering by a label that contains a space works again
- The bookmark list no longer stays empty when the server cannot determine the size of a single thumbnail

### Translations

- Updated **Swedish** translation, contributed by AntonPalmqvist

## Version 3.1.0

### Unread Count Badge

- **Optional app-icon badge** showing your number of unread articles
- Mirrors the Unread tab and refreshes when you open the app or archive/delete an article
- Turn it on in Settings → Reading Settings ("Show Unread Count on App Icon"); off by default

### "After Archiving" Options

- **Choose what happens when you archive or delete the article you're reading:** stay on it, open the next one in your list, or return to the list
- New picker in Settings → Reading Settings

### Open Saved Articles from the Share Sheet

- Turn on **"Open after save"** in the **Share Extension** and the article opens in Readeck as soon as it is saved
- The reader waits for the server to finish preparing a freshly saved article instead of showing a blank page

### Reader

- Added a **Delete** option to the article reading view's menu, so you can remove the current article without going back to the list

### Hall of Fame

- New **Settings → Hall of Fame** screen crediting the Readeck project founder, the app maintainer, and everyone who has contributed
- Tap a person to open their GitHub or Codeberg profile

### Bug Fixes & Stability

- More robust OAuth login (clearer retries, guards against double taps)
- More defensive handling of the server info/version response
- Automatic recovery from transient gateway errors (502/503/504 and Cloudflare 52x) when loading large articles
- The bookmark type filter (Articles/Videos/Pictures) is now preserved when the list reloads

## Version 3.0.0

### Granular Reader Styling

**Full control over your reading experience**
- Numeric font size slider (10-30px) for precise text sizing
- Adjustable horizontal margins (0-40px)
- Line height control (1.0-2.5) for comfortable line density
- Toggle to hide progress bar, word count/reading time, or hero image

**Color Themes**
- 7 built-in color themes: System, Sepia, Night Blue, Mint, Solarized Light, Solarized Dark, Gray
- Custom color picker for background and text color
- Colors apply to both the article content and the native UI (title, metadata)

**Metadata Cleanup**
- Compact author format without "Author:" prefix
- Author and date combined on one line
- Source URL moved to a safari icon next to the title

**Power User**
- Custom CSS injection for full styling control
- All reader settings accessible from both the article view and app settings

### Disable Back Swipe in Reader

- **New setting to disable the edge swipe back gesture** in the article reader
- Makes it easier to select and highlight text near the screen edges
- Toggle in Settings → Reading Settings
- Adds a dedicated back button in the navigation bar when enabled

---

## Version 2.1.0

### Bug Fixes & Improvements

- **Fix: Annotations now display correctly** when reopening articles (thanks @sibson)
- **New: Reset reading progress** via context menu (thanks @astratto)
- Improved error handling and stability fixes

---

## Version 2.0.0

### 📖 Offline Reading - The Feature You've Been Waiting For!

**Read your articles without internet connection**
- enable offline reading in settings, the default is off
- Automatic background sync keeps your unread articles cached and ready
- Cache syncs automatically every 4 hours when you open the app
- Manual sync button for instant updates anytime
- Article images are pre-downloaded for offline viewing (optional)
- Smart cleanup removes old cached articles automatically

**Smart offline experience**
- Visual offline banner shows when network is unavailable
- App automatically loads cached articles when offline
- Cache-first loading for instant article access and better performance
- Choose how many articles to cache (5-100 articles)
- Note: When using a VPN, the app will show as online even if you are in Flight Mode

**Offline settings & management**
- New dedicated offline settings screen
- Enable or disable offline mode with toggle
- View cache size and last sync timestamp
- **Preview cached articles**: see which articles are available offline
- Clear cache with one tap
- Monitor cache usage in settings

### Extended Font Selection

**10 new beautiful fonts for better reading**
- New serif fonts: Literata, Merriweather, Source Serif
- New sans-serif fonts: Lato, Montserrat, Source Sans
- Apple system fonts: SF Pro, New York, Charter
- All fonts are open-source (OFL 1.1 licensed)
- Improved font rendering in article reader
- Font changes take effect immediately

### Annotations & Highlighting Improvements

- **Localized highlight button** - now appears in your device language
- Improved annotation creation through API integration
- Better error handling for annotation sync

### Open Source Licenses

- **New licenses view** in settings
- View all open-source fonts and their licenses
- Direct links to license files
- Full transparency about used libraries

### Modern Login with OAuth 2.0

**Easier and more secure login**
- Login through your browser instead of username and password
- More secure authentication method
- Works automatically if your server supports it
- Seamless fallback to classic login for older servers
- No configuration needed - the app detects the best login method

### Improved Setup Experience

**Better onboarding and sharing**
- Smoother onboarding flow when setting up the app
- Share Extension shows helpful messages when you're not logged in
- Clearer error messages if your session has expired
- Prevents sync issues during initial setup

### ⚡️ Performance & Improvements

- **VPN & Private Network support** - Connect to your Readeck server via VPN (like Tailscale) or private networks. Supports HTTP connections and self-signed certificates for home/private server setups
- Various stability improvements


---

## Version 1.2.0

### Annotations & Highlighting

- **Highlight important passages** directly in your articles
- Select text to bring up a beautiful color picker overlay
- Choose from four distinct colors: yellow, green, blue, and red
- Your highlights are saved and synced across devices
- Tap on annotations in the list to jump directly to that passage in the article
- Glass morphism design for a modern, elegant look

### Performance Improvements

- **Dramatically faster label loading** - especially with 1000+ labels
- Labels now load instantly, even without internet connection
- Share Extension loads much faster
- Better performance when working with many labels
- Improved overall app stability

### Settings Redesign

- **Completely redesigned settings screen** with native iOS style
- Font settings moved to dedicated screen with larger preview
- Reorganized sections for better overview
- Inline explanations directly under settings
- Cleaner app info footer with muted styling
- Combined legal, privacy and support into one section

### Tag Management Improvements

- **Handles 1000+ tags smoothly** - no more lag or slowdowns
- **Tags now load from local database** - no internet required
- Choose your preferred tag sorting: by usage count or alphabetically
- Tags sync automatically in the background
- Share Extension shows your 150 most-used tags instantly
- Better offline support for managing tags
- Faster and more responsive tag selection

### Fixes & Improvements

- Better color consistency throughout the app
- Improved text selection in articles
- Better formatted release notes
- Various bug fixes and stability improvements

---

## Version 1.1.0

There is a lot of feature reqeusts and improvements in this release which are based on your feedback. Thank you so much for that! If you like the new features, please consider leaving a review on the App Store to support further development.

### Modern Reading Experience (iOS 26+)

- **Completely rebuilt article view** for the latest iOS version
- Smoother scrolling and faster page loading
- Better battery life and memory usage
- Native iOS integration for the best experience

### Quick Actions

- **Smart action buttons** appear automatically when you're almost done reading
- Beautiful, modern design that blends with your content
- Quickly favorite or archive articles without scrolling back up
- Buttons fade away elegantly when you scroll back
- Your progress bar now reflects the entire article length

### Beautiful Article Images

- **Article header images now display properly** without awkward cropping
- Full images with a subtle blurred background
- Tap to view images in full screen

### Smoother Performance

- **Dramatically improved scrolling** - no more stuttering or lag
- Faster article loading times
- Better handling of long articles with many images
- Overall snappier app experience

### Open Links Your Way

- **Choose your preferred browser** for opening links
- Open in Safari or in-app browser
- Thanks to christian-putzke for this contribution!

### Fixes & Improvements

- Articles no longer overflow the screen width
- Fixed spacing issues in article view
- Improved progress calculation accuracy
- Better handling of article content
- Fixed issues with label names containing spaces

---

## Version 1.0 (Initial Release)

### Core Features

- Browse and read saved articles
- Bookmark management with labels
- Full article view with custom fonts
- Text-to-speech support (Beta)
- Archive and favorite functionality
- Choose different Layouts (Compact, Magazine, Natural)

### Reading Experience

- Clean, distraction-free reading interface
- Customizable font settings
- Header Image viewer with zoom support
- Progress tracking per article
- Dark mode support

### Organization

- Label system for categorization (multi-select)
- Search
- Archive completed articles
- Jump to last read position

### Share Extension

- Save articles from other apps
- Quick access to save and label bookmarks
- Save Bookmarks offline if your server is not reachable and sync later



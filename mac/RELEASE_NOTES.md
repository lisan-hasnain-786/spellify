Fixes for the Mac app. The Windows app is unchanged, so its download is still 1.1.0.

## Fixed on Mac

- Closing the word list, or a message opened from the menu bar, takes you back to the app you were in. Before, VoiceOver was left with no window.
- "Add to My List" says a word was added only once it is saved.
- A word list that can't be read is kept beside the new one. Before, the next word you added replaced it.
- Spellify's windows always take the keyboard, so what you type goes to Spellify and not to the app behind it.

## Install on a Mac

1. Open the Mac zip file and move **Spellify** to your Applications folder. Needs macOS 14 or later, Apple silicon or Intel.
2. Open Spellify. Not notarized by Apple, so macOS blocks it the first time: open **System Settings > Privacy & Security** and choose **Open Anyway**.
3. In **Privacy & Security > Accessibility** (called **Device Control and Data Access** on macOS 27), switch on **Spellify**. If you are replacing an earlier version and it does not respond, remove Spellify from that list and add it again.

## Install on Windows

1. Extract the Windows zip file and move `Spellify.exe` somewhere permanent.
2. Run it. The app is not code signed, so SmartScreen may warn you. If you trust this build, choose **More info**, then **Run anyway**.

## What was checked

The automated Mac tests passed on a GitHub test Mac, and the built app opened there. VoiceOver also ran through Spellify's windows on that Mac, but no person has listened to it yet.

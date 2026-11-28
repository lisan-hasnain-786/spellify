# Spellify

A spelling, grammar and word-choice checker for Mac and Windows that only appears when you ask for it. Put the cursor in a text field, press the shortcut, review the suggestions in a window, then Accept or cancel. Check a word, sentence, line, paragraph or the whole text. It is built to be used from the keyboard and with a screen reader. Nothing watches your typing and nothing pops up on its own.

| | Mac | Windows |
|---|---|---|
| Lives in | Menu bar | System tray (notification area) |
| Shortcut | Control+Command+Shift+S | Control+Shift+S |
| Spelling | macOS spell checker | Windows spell checker |
| Grammar and confused words | Built-in rules, plus macOS grammar checking | Built-in rules |
| Whole-text rewrites | Apple's on-device model, where available | Not available |

## Download

Ready-made builds for both systems are on the [Releases page](https://github.com/lisan-hasnain-786/spellify/releases).

## Choose what gets checked

- **With text selected**, only the selection is checked.
- **With nothing selected**, Spellify checks the part you chose in the menu bar or tray menu, "Check when nothing is selected": **Whole text** (the starting setting), **Paragraph**, **Line**, **Sentence** or **Word**, around the cursor.
- In the window, the **Check** box switches between these for the text you are working on, without changing the menu setting.

| Choice | What it means |
|---|---|
| Word | The word at the cursor, or the one just before it |
| Sentence | Up to the next full stop, question mark or exclamation mark, within one line |
| Line | Text between two line breaks. A long line that wraps on screen counts as one line |
| Paragraph | Neighbouring lines with no blank line between them |

The Check box appears only when the app tells Spellify where the cursor is. Otherwise, such as in some web editors and in word processors, the whole text or your selection is used.

## Privacy

- Your text is checked on your own computer. Spellify makes no network connections.
- Password fields are never read.
- Text is read only when you press the shortcut. It is not saved or logged. On Mac, the system log records which app Spellify read from, how many characters and whether the change worked, never the text.
- When Spellify has to use the clipboard, it puts your previous clipboard contents back.

## Mac

### Requirements

- macOS 14 or later.
- Xcode or its command line tools, with Swift 5.10 or later, to build. Tested with Xcode 27.2 on macOS 27.2.
- The on-device rewrites also need an Xcode that includes Apple's Foundation Models framework (Xcode 26 or later), and macOS 26 or later with Apple Intelligence switched on. Everything else works without them.

### Install a release

1. From the latest release, download the `mac.zip` file, open it, and move **Spellify** to your Applications folder.
2. Open Spellify. The release is not notarized by Apple, so macOS blocks it the first time.
3. Open System Settings, then Privacy & Security, find the message about Spellify, and choose **Open Anyway**.
4. Grant the permission described below.

### Build and install from source

In Terminal, from the folder containing this file:

```bash
./mac/install.sh
```

This builds the app, copies it to your Applications folder and opens it. To build without installing, run `./mac/build.sh`; the app is then in `mac/dist`.

The build is signed with the first code signing identity in your keychain, if you have one. This lets macOS remember the Accessibility permission when you rebuild. Without one, the app is signed ad hoc, and you may need to remove Spellify from the Accessibility list and add it again after each rebuild.

### Permission

Spellify needs **Accessibility** access to read the focused text field and to put corrections into it.

1. Open System Settings, then Privacy & Security, then Accessibility. On macOS 27 this list is called **Device Control and Data Access**.
2. Switch on **Spellify**.

macOS asks for this the first time Spellify opens. The Spellify menu also has "Allow Accessibility Access…" until it is granted.

### Use

1. Click into any text field. To check particular text, select it. Otherwise the cursor position decides, as described in "Choose what gets checked".
2. Press **Control+Command+Shift+S**.
3. The window opens with the focus on the **Suggestions** list. Move through it with the up and down arrows.
4. To pick a different suggestion, or to leave a word alone, Tab to **Replace with**, press Space and choose.
5. Press **Return** to Accept, or **Escape** to cancel. Cancelling changes nothing.

| Key | Action |
|---|---|
| Return | Accept. On a focused button, presses that button. In the corrected text, types a new line. |
| Command+Return | Accept from anywhere in the window |
| Escape | Cancel |
| Tab, Shift+Tab | Move between controls |
| Command+D | Add the selected word to your list |
| Command+L | Open your word list |
| Command+Shift+C | Copy the corrected text |

The **Corrected text** box can be edited before you accept. Changing a suggestion or the version rebuilds that box and discards your typing.

The **Version** pop-up switches the corrected text between your suggestion choices, the original, and, when the on-device model is available, an AI proofread and a clearer wording. These arrive a few seconds after the window opens and VoiceOver announces them. They are never applied unless you choose one and accept. Check them carefully: the model can change your meaning. Turn them off with "On-Device AI Rewrites" in the Spellify menu.

The menu bar item also has "Check When Nothing Is Selected", "My Word List…", "Open at Login" and "Quit Spellify".

Note: while Spellify is running it takes Control+Command+Shift+S.

## Windows

### Requirements

- Windows 10 or 11, 64-bit.
- An installed Windows language with spell checking (English is included on English systems).

### Install

Option 1, download the built app:

1. From the latest release, download the `windows-x64.zip` file and extract `Spellify.exe`.
2. Move it somewhere permanent, then run it.

The app is not code signed, so Windows SmartScreen may warn you the first time. Choose "More info", then "Run anyway", if you trust this build.

Option 2, build it yourself with the [.NET 10 SDK](https://dotnet.microsoft.com/download):

```bash
dotnet publish windows/Spellify.App -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o windows/dist
```

### Permission

No permission prompt is needed. Windows does not let an ordinary app type into an app that is running as administrator, so corrections cannot be applied there.

### Use

1. Click into a text field. To check only part of the text, select that part. In word processors and other document editors, you must select the text first.
2. Press **Control+Shift+S**.
3. The window opens with the focus on the **Suggestions** list. Move through it with the arrow keys.
4. To pick a different suggestion, or to leave a word alone, Tab to **Replace with** and use the arrow keys.
5. Press **Enter** to Accept, or **Escape** to cancel.

| Key | Action |
|---|---|
| Enter | Accept. On a focused button, presses that button. In the corrected text, types a new line. |
| Control+Enter | Accept from anywhere in the window |
| Escape | Cancel |
| Alt+K | Check: word, sentence, line, paragraph or whole text |
| Alt+C | Corrected text |
| Alt+S | Suggestions list |
| Alt+R | Replace with |
| Alt+D | Add the selected word to your list |
| Alt+M | Open your word list |
| Alt+P | Copy the corrected text |
| Alt+A | Accept |

To reach the tray icon from the keyboard, press Windows+B, use the arrow keys to find **Spellify**, then press Shift+F10 or the Applications key. The menu has "Check when nothing is selected", "My word list", "Start with Windows" and "Exit".

### NVDA, JAWS and Narrator

The window uses standard Windows controls, each with a name, and can be used with the keyboard alone. Spellify asks the screen reader to announce results such as a change of what is being checked. An automated test confirms that the controls in the running app have names. Speech from NVDA, JAWS and Narrator has not been tested; please report anything that is silent or unclear.

After fixing a word, sentence, line or paragraph on Windows, the cursor may move to the end of the text box, because Spellify puts the whole box back with only that part changed. A text box longer than 20,000 characters needs a selection.

Note: Control+Shift+S is "Save As" in many programs. While Spellify is running it takes that shortcut.

## Your word list

The request for this app included "add a list". Spellify reads that as two things:

- A **list of suggestions** in the window, one row for each problem found.
- A **personal word list**. "Add to my list" stops a word being flagged. "My word list" lets you view, add and remove words.

It is a plain text file, one word per line:

- Mac: `~/Library/Application Support/Spellify/words.txt`
- Windows: `%APPDATA%\Spellify\words.txt`

## Limitations

- The grammar rules catch common mistakes, such as "their", "there" and "they're", "your" and "you're", "could of", verb agreement, repeated words, "a" and "an", and punctuation. They are not a full grammar parser. They will miss some mistakes and can occasionally suggest a change that is wrong, so read the suggestions before accepting.
- The rules are written for English.
- Spellify does not change text in terminal windows, because a replacement could run as a command.
- Some apps do not share their text with accessibility tools. Select the text first. If Spellify still finds nothing, it cannot work in that field.
- Up to 20,000 characters are checked at a time.
- Formatting: on Mac, Spellify changes only the words that differ where the app allows it. Where it has to paste, and always on Windows, the replaced text is pasted as plain text, so bold, links and similar formatting inside it can be lost. In rich editors, select a small part.
- Undo in the target app may need one step for each change.

## Development

- `shared/rules.json` holds the grammar rules used by both apps.
- `shared/scope-cases.json` holds cursor positions and the word, sentence, line or paragraph expected there.
- `shared/test-cases.json` holds sentences and their expected corrections. Both test suites run them. Add a case whenever you change a rule, including a correct sentence that must stay unchanged.

Mac tests:

```bash
swift test --package-path mac
```

After building, this checks the app bundle's rules, correction, menu and shortcut registration, without reading any other app:

```bash
mac/dist/Spellify.app/Contents/MacOS/Spellify --self-test
```

Windows tests (on Windows, in an interactive desktop session, because some tests press real keys):

```bash
dotnet test windows/Spellify.Tests
```

GitHub Actions builds and tests the Windows app on each push that changes it. The Mac tests run on your own Mac.

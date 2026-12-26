# Stream Deck +

My keys and dials: the plugin (`deck/`) and the layout (`layout/`).

## Set up a new Mac

Needs an Apple Silicon Mac with macOS 14.4 or later.

1. In the dotfiles folder: `make brew && make install`
2. Open the Stream Deck app once with the device connected.
3. `streamdeck/setup.sh`, and confirm both prompts in the app.
4. In the app, switch to the profile **Fred's Deck** and delete the default one.
5. Allow control of Spotify when macOS asks.
6. Turn on Preferences > AI > HTTP server in the Stream Deck app. The brightness key (K2) needs it.
7. Discord (K6): add the app's ID and secret to the Keychain, then press K6 and authorize.

   ```sh
   security add-generic-password -U -s streamdeck-discord -a <client ID> -w
   ```

   The ID is in Discord's developer portal, under "OAuth2" of my app. Don't reset the secret there,
   because that breaks the other Mac. Print it on the other Mac instead:
   `security find-generic-password -s streamdeck-discord -w`

8. To let Claude change the layout:

   ```sh
   claude mcp add --transport http --scope user streamdeck http://127.0.0.1:29001/mcp
   ```

## Move changes between Macs

- **Plugin:** commit it, then on the other Mac pull and run `deck/build.sh && open deck/*.streamDeckPlugin`.
- **Layout:** `./layout.py save` and commit. On the other Mac pull and run `./layout.py open`, then delete
  the older "Fred's Deck" profile, because importing always adds a new one.

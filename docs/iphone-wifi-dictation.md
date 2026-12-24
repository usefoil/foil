# iPhone Dictation

[Join the iPhone beta](https://testflight.apple.com/join/uraQHmqj) on your iPhone. Follow Apple’s instructions to install TestFlight and Foil Dictation.

Use iOS 17 or later and [Foil for Mac](https://github.com/usefoil/foil/releases/latest) 1.17.0 or later on macOS 14 or later. Connect both devices to the same private IPv4 Wi-Fi network. The network must allow devices to reach each other.

## Approve a phone

1. In Foil on the Mac, choose **Transcription** and start a local model. You can use the managed model or the built-in external local whisper.cpp preset. Cloud and custom endpoints are excluded.
2. On your Mac, open **Foil → iPhone Dictation → Pair iPhone**. This starts sharing and shows a private QR code. For another phone, turn on **Allow iPhone connections** and choose **Pair another iPhone**.
3. On the same Wi-Fi, open Foil on iPhone and tap **Scan QR code**. Allow Camera and Local Network access if asked. You can set the name before scanning or use **Pairing options** for manual entry.
4. Compare the six digits and click **Allow connection** on the Mac only if they match and you started the request. Otherwise click **Deny**. Invitations expire after two minutes.
5. In the iOS Release build, allow microphone access in Foil. Tap **Open Foil Settings → Keyboards** and enable **Foil Keyboard** and **Allow Full Access**. Return to Foil, tap **Try dictation here**, hold the globe or smiley and select Foil Keyboard.
6. Enable **Dictate in place** in **Setup & tools** if prompted. In the practice field, tap the keyboard mic, wait for **Listening**, speak and tap again to finish. Keep the field focused until the text appears.

## Everyday use

Keep Foil open on the Mac. Select Foil Keyboard on the phone and tap the mic to start. Manual is the default on phones without a saved setting. Tap again to finish. To stop automatically after 2, 5 or 10 seconds of quiet, choose **Setup & tools → Stop after pause** on the phone.

**Long recordings** require updates on both devices. Update the Mac first. Mac 1.17.0 and earlier reject clips longer than 92 seconds. With the updated builds, either keyboard mode shows a countdown for the last 30 seconds and submits the recording at ten minutes. Keep the original field focused until the text appears.

For the fallback, tap **Use app** and switch to Foil. When **Mic ready** appears, return to the text field. You have five minutes to start a clip. An active dictation can continue past that window. Foil discards audio between dictations. Tap the keyboard mic to start each clip and tap again to finish. Choose **Turn off mic** in Foil to end the session early.

Turning off **Allow iPhone connections** stops sharing and clears automatic resume. Pairings stay saved. Use **Revoke** to remove a device. **Resume sharing when Foil opens** is optional and requires an approved phone.

## Identify and rename a phone

Open **Foil → iPhone Dictation** on the Mac. On the phone, tap **Setup & tools → Identify on Mac**. Click **Rename** on the highlighted row. When two phones have the same name, their six-character IDs appear beside their names. Hover over any name to see its ID. This label stays with that approval. Tap **Check connection** on the phone to refresh the name. For an older phone, dictate once and look for the device next to **Transcript sent**. A new pairing creates a new tag, even for the same phone.

Compare **Dictation activity** on the Mac with **Setup & tools → Dictation activity** on the phone. Identify works without a microphone and gives both devices the same eight-character request number. A dictation also shares a request number when both ends support it. Older clients get a Mac-only number. **Transcript sent** confirms a Mac response. **Insertion requested** means the keyboard asked the destination app to insert the text. Check the field itself to confirm the result.

The Mac keeps its last 100 events and the latest successful return time per phone. This includes events from **This Mac** and each approved phone. The phone keeps up to 30 app events and 30 keyboard events. Clear activity on each device separately. These lists exclude dictation text, audio and credentials. The separate rotating Mac diagnostic log can include short tags, request numbers, outcomes and timing.

## Test automatic reconnection

1. With an approved iPhone and a local Whisper provider selected, turn on **Resume sharing when Foil opens** on the Mac. This also turns on **Allow iPhone connections**. Foil waits for Wi-Fi and Whisper if needed. Leave Foil on its main screen on iPhone and end any active mic session.
2. Quit Foil on Mac and open it again. Allow time for the local model to start. The phone should show the same Mac and model again without a QR code. Verify a new dictation in a blank field.
3. Sleep and wake the Mac or move both devices to another private Wi-Fi network. Allow Local Network access if prompted. The Mac recreates its listeners. A previously approved phone can reach a changed address or port through Bonjour.
4. Turn off **Resume sharing when Foil opens**. The current connection should still work. Turn Resume back on, then turn **Allow iPhone connections** off. This clears automatic startup, cancels pending invitations and preserves device approvals. Quit and reopen Foil to confirm it stays off.

The setting resumes sharing when Foil itself starts. It does not launch Foil at login or wake the Mac. The iPhone checks while the main screen is active and idle, then waits 30 seconds after success or 5 seconds after failure before checking again. The phone also verifies the Mac before arming. A connection check never activates the microphone.

## Manage access and troubleshoot

- If the phone says **Mac saved** but the Mac shows **No approved iPhones**, scan a fresh QR code from **Setup & tools → Use my Mac**. The phone can keep its saved entry while you pair again. Resume appears after approval.
- **Revoke** on the Mac removes an individual approval and closes that device’s connections. **Forget Mac** on the phone deletes only its saved credential. Revoke the old approval if you lose a phone, re-pair it, or the phone fails to finish setup. Up to eight phones can be approved.
- The active local model is read for each request. Changing managed models affects subsequent clips. Switching to a cloud or custom provider stops sharing. The external preset uses the server at 127.0.0.1 port 8080, requires a successful health check and refuses redirects. Foil cannot identify an externally started model or control what a third-party server does. Use a trusted local whisper.cpp installation.
- Check Wi-Fi isolation, firewall, Local Network permission, local model and sharing state if verification fails. On phase 2E builds, wait for rediscovery after an address or port change. Guest networks may block Bonjour or direct connections. Check the network before replacing a pairing. A failed keyboard transfer offers explicit retry or discard on iPhone. There is no automatic cloud retry.
- Last-contact times reset on launch. They do not indicate a continuous connection. Stopping sharing or revoking cannot retract audio already received by the Mac.

## Implementation

The two WiFiDictationWire.swift copies must stay identical. The invitation listener accepts one pending join request up to 512 bytes. Each approved phone receives a separate random 32-byte TLS pre-shared key and its own listening port. Invitation and device credentials are distinct. Listeners bind to the private Wi-Fi address and require TLS 1.2 with PSK AES-128-GCM SHA-256. There is no tunnel or remote route. Treat invitations and credentials as secrets.

A connection carries one length-prefixed request and response. An empty request checks model health. A ready reply advertising activity version 1 enables the identify message and a request UUID prefix for audio. The authenticated listener determines the source independently of that UUID. Older peers continue to use raw audio frames. For transcription, the phone sends a completed AAC/M4A clip up to 4 MiB, with a ten-minute recording limit. The response is JSON up to 256 KiB. The Mac allows eight connections and one phone transcription at a time. It removes its temporary clip after processing and skips cleanup providers, desktop history and paste.

## Verification

- The phase 2C WiFiDictationTests exercise real TLS sockets over loopback. They cover a wrong key, oversized frames, invitation expiry, denial, canceled and stale requests, selective revocation, restarting sharing and failed revocation storage. The opt-in testInstalledWhisperAfterApprovalAndModelChange takes a synthetic blue train M4A via TEST_RUNNER_FOIL_WIFI_QA_CLIP. It switches from a test model to the installed checksum-verified base.en runtime on one approved connection identity and checks the recognized phrase.
- The opt-in testPhysicalWiFiSession accepts a fresh owner-only directory via TEST_RUNNER_FOIL_WIFI_QA_DIRECTORY. It writes a temporary invitation and status. Compare the number with the phone before creating an allow-###### file named with those six digits. Create a stop file after a transcript returns. The harness stores approvals in memory and removes the invitation on exit. Keep the directory outside version control.
- The earlier phase 2B physical test verified local Wi-Fi transport and insertion in a two-field app using an isolated keyboard build. It predates QR pairing and per-device approval. The new Mac UI, camera scan, physical approval and the external local server route still need interactive verification.


## Phase 2D verification

The signed 57.3 Mac and 19 iPhone builds were installed in place. An isolated loopback probe used the Mac server with a memory-only approval store and a test model. The approved health check returned the expected model and computer name. An unavailable model returned neither. The two wire files matched byte for byte. The optional metadata is sent only in a successful approved health reply. Sharing remains off after relaunch, and no remote transport is active.

The previous manual Notes check showed a 46-character keyboard insertion request and a corresponding local Medium English request. The 478 ms interval ran from stop to keyboard consumption. It did not measure the host edit itself. The new practice field adds that independent check. A complete manual run of the new guide on both installed builds is still needed. No Mac UI tests ran for phase 2D.

## Phase 2E verification

Build 57.4 advertises a separate opaque Bonjour service per approval. Invitations stay direct-only. Clients try the cached or saved address, then the paired service. Only a successful TLS connection to a private IPv4 peer can be used for a request. Endpoint fallback finishes before sending the frame. Lost responses never trigger automatic clip replay.

Eight isolated Mac tests passed using the server and wire code with an in-memory store and a fixture model. Tests covered restart consent, delayed model availability, simulated Wi-Fi loss and address changes, wake, stale invitations, revocation and Off while reconnecting. The matching physical iPhone probe used a deliberately stale address and a temporary listener. An initial lookup needed a retry. After the listener stopped and reopened on a different port, the phone received the second ready response in 4.618 seconds, with zero transcription requests. The diagnostic app and test credential were removed. The installed Mac UI, real sleep and router changes still need a manual walkthrough.

### Resume fix in Mac build 57.6

The original server rejected Resume while sharing was off, even with an approved phone. A regression test reproduced both failures to save the preference and to start sharing. All ten isolated networking tests passed after the fix. The new tests also exercise a missing approval on launch, revoking the last phone and disabling Resume while keeping the current session available.

On a signed app launch with the local model running and zero approved iPhones, Foil cleared the startup preference and opened no listener. This is intentional. A new pairing requires a matching code and explicit approval. No Mac UI tests ran.

After fresh QR approval on iPhone-preview, the signed Mac app sent a ready reply. The first restart used a directly enabled preference. Closing Setup & tools on iPhone triggered a fresh connection check. A second restart left preferences untouched. The listener was ready after 5.1 seconds, and the Mac sent an authenticated ready response after 16.2 seconds without another scan. The phone showed Medium English. This check covered connectivity only.

## Phase 2J verification

The installed Mac build 57.8 and local iOS Release build 40 reconnected using the saved approval. Identify produced one matching device tag and request number in the iPhone activity screen, the Mac's stored activity and the rotating diagnostic log. The microphone stayed off. The Mac resumed sharing and loaded its managed Medium English model with three saved approvals. A saved approval does not prove a physical phone is currently connected.

Two authenticated loopback clients used the same initial label. Tests exercised an unsuccessful save, a successful rename with credentials unchanged, an older raw clip, a new tagged clip and removal of exactly one approval. The server attributed the clips to different rows. A separate test checked truncation, restart persistence and clearing. Simulator tests covered old-server handling and correlation on iOS. Physical cross-phone dictation and the Mac rename UI remain manual checks.

The first run of TranscriptionControllerTests cleared the production preferences domain. Those tests now use a disposable suite. For hosted unit tests on a daily-use Mac, also pass a separate host identifier such as `FOIL_APP_BUNDLE_IDENTIFIER=com.neonwatty.Foil.Phase2JTests` to xcodebuild. The isolated rerun preserved both a test-host sentinel and the entire installed preference domain. The earlier domain had no full backup. Core local transcription, hotkey and sharing choices were reconstructed from available evidence.

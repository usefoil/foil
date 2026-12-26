# Foil Dev on Mac · manual walkthrough

**Goal** — Speak once, get the intended words once at the right caret, and recover the text if delivery fails. A success message alone cannot establish delivery.

Run one numbered case at a time. State the expected outcome first, observe the actual destination, record the result, then reset the scratch fields. On a failure, stop that path and capture the smallest safe reproduction before changing anything. Keep the first result when rerunning.

## Before each pass

- Use the **MacBook Air** for desktop QA while the primary Mac is in use. Identify the installed **Foil Dev** by app path, bundle ID, version and build. Check the running build against the changes under review. Note macOS and appearance. Use normal app controls and keep separate results for simulated runs.
- Check for a second Foil and confirm the effective shortcut and hold/toggle mode in Dev. Both installations may have Globe/Fn saved. **Avoid Globe/Fn while both run.** If uncertain, mark the shortcut blocked and use the verified Dev menu. Leave existing apps running.
- For speaker-to-microphone checks, confirm the laptop lid is open and the desktop is unlocked. If the lid is closed, record the microphone check as blocked. Use synthetic files to check local transcription and delivery separately.
- Start with **01**. For live cases use a disposable desktop with test-only data, an idle mic, an empty queue, and approved local transcription and cleanup. Confirm the speaker and clipboard use before recording. If setup is incomplete, record the blocker and the recovery action offered. Leave permissions, accounts, paid services and personal data alone.
- Set up **A** in a new plain-text TextEdit document and **B** in an offline browser text area with no submit action. Use fresh lines such as `A [ ] end` and `B [ ] end`, placing the caret inside the brackets. Never use a real chat, terminal or agent input. Stop immediately if focus leaves the controlled targets unexpectedly.
- Note the current paste destination, queue mode, clipboard preference, cleanup profile and history setting. Use a unique spoken number per attempt. Only test clipboard contents with a known disposable marker, such as `foil-check-17`. Never inspect a pre-existing clipboard. Live runs can create history entries.

## Checks that need the actual interface

- **Studio** — Open the macOS menu bar item with incomplete setup and again after a successful dictation. Click More and use a newly revealed action. Verify that the middle of the menu is visible and usable between header and footer. Record whether Copy and Paste Again are reachable. A separate window hosting the same view can size it differently.
- **Shortcut hint** — In a disposable profile with setup complete, change Recording from Right Command to Globe / Fn, then change Hold to Toggle. Reopen Studio after each change without relaunching. Expect “Hold Globe/Fn to talk” and then “Press Globe/Fn to talk”. Check the label separately from physical key handling.
- **iPhone without a physical phone** — Open iPhone Dictation before local setup. Follow Transcription, start a verified model, return and look for Pair iPhone with sharing off. Leave real sharing off. In a separate loopback run check the scan instruction, QR visibility, manual alternative, expiry, Cancel and code comparison with a test phone. Test the smallest window too. Exclude QR images and approval codes from evidence. Keep physical pairing and phone insertion separate.

## Everyday pass

| ID | User task and steps | What to check |
| --- | --- | --- |
| 01 | **Find my way around.** Open Studio from the menu bar. Identify readiness, the recording gesture and how to get help. Reopen and click the mark, the gap beside it and the name separately. Try the Settings footer, then ⌘, with Dev frontmost. Find the input, transcription model and cleanup controls. Follow Paste → Experimental. Locate iPhone Dictation and Agent Access. | The transparent mark is legible. All three header clicks open Home. Both Settings routes open General. The selected sidebar item matches the pane. Paste summaries agree with Experimental. Storage and What’s New remain reachable at the smallest window size. A missing prerequisite should offer a relevant next step. |
| 02 | **Dictate an agent instruction.** With automatic paste enabled and A focused, use the displayed gesture. Say “Rename the blue lantern file to version seventeen. Do not delete the original.” Stop according to the mode. | Recording, audio activity, processing and return to idle are understandable. Read A and B. A has one insertion between the markers. B is unchanged. Check the number, negation and final words against the speech, then compare the insertion with Foil’s final text. Verify clipboard retention or restoration by pasting into a separate scratch line. |
| 03 | **Cancel and start over.** Refocus A. Use Studio → Record, say “Discard orange kite eighteen,” then Cancel while recording. Wait for idle. Record again with the menu and use Stop on a fresh phrase. | The canceled phrase never appears in either field, the queue, recent results or History. The previous successful result remains available. Only the second phrase lands, once. Watch for a stuck mic or a delayed insertion. |
| 04 | **Write a polished message.** In B, use the configured writing profile. Say “Hi Sam, um, the review moved to Friday at three. Please keep both drafts.” Compare with the prompt in 02. | B alone receives a readable message. Friday, three and both drafts survive. Judge cleanup against the actual profile. If available, check Copy original in a scratch line. Record absent profiles as untested and avoid changing defaults to force this case. |
| 05 | **Switch apps mid-thought.** Start in A, switch to B while still recording, say a fresh phrase and finish in B. Predict the target from Paste before starting. | With **Active app**, only B changes. With **Starting app**, only A changes. Check both fields, surrounding text, insertion count and final focus. If the queue is on, expect neither field to change until delivery and use 07. Stop the run on any wrong-target paste. |
| 06 | **Reuse the right words.** With two distinct test results, put the caret in A and click Studio → Paste Again. Check both fields. Without touching the keyboard, reopen Studio with one click and repeat. Expand recent results. Open History from the footer, search for the older test phrase, Copy it and manually paste into another line. | Each click inserts the newest result exactly once at the caret. Studio dismisses, A retains focus, B stays unchanged and the clipboard follows the preference. Verify the next click reopens Studio without a stuck Command key. The manual paste matches the older result. With history off, check that no new saved rows appeared and test only the available in-session actions. |

If queueing is enabled, check that text waits before delivery in 02–04 and use 07 for delivery. Keep automatic insertion marked untested. Do not change routing just to get a pass.

## Targeted follow-ups

| ID | When to run | Challenge and expected outcome |
| --- | --- | --- |
| 07 | **Recover undelivered text** with an isolated queue | Queue a phrase from A, switch to B and use Paste Next. Check A once, B unchanged and focus returned as expected. Repeat with a fresh item and close only the disposable target window before delivery. B must stay untouched. Check that the item remains recoverable, Copy it and verify the exact text manually in a fresh field. See [queued paste](queued-paste-compatibility-smoke.md). |
| 08 | **Personalize writing** with disposable settings | Add a test term, dictate it, correct a test result and re-clean it. Verify spelling in the destination and original text in History. Remove only the test term. See [vocabulary and history](vocabulary-history-ux-local-qa.md). |
| 09 | **Set up and recover** on a fresh test profile | Exercise [setup](setup-permission-regression-matrix.md) and practice. Missing access must block readiness. Practice must leave external fields and History untouched. Separately try an approved [microphone](microphone-qa.md) or [provider](provider-qa-xcuitest.md) failure. Verify the explanation, retry and one recovered result. |
| 10 | **Manage my data and connections** in separate scoped runs | Check Insights against test activity and Storage against history behavior. Review Agent Access with a test request and confirm an unapproved edit cannot change vocabulary. For [iPhone Dictation](iphone-wifi-dictation.md), use an approved test phone, reconnect and verify actual insertion in the phone’s practice field. Record each independently. |

Repeat 01 and the idle, recording and result views in light and dark appearances when available. Record each appearance separately. Leave system appearance unchanged on a shared desktop. For every case note the first confusing label, extra click, missed target, clipped control or unclear state, even on a functional pass.

## Record and reset

Use one [evidence receipt](acceptance-evidence.md) per case or variant. Keep only synthetic observations. Omit personal history, audio, credentials and pairing details.

```text
Run / build / appearance / case / attempt / active settings
Status — PASS / FAIL / BLOCKED / NOT RUN
Claim and expected outcome —
Strongest realistic failure mode —
Action and evidence — A before/after, B before/after, focus, relevant clipboard/history/queue
UX friction —
Residual risk or blocker / next check / owner —
Cleanup verified —
```

End at idle. Remove only this run’s disposable items, close scratch surfaces, restore any agreed test changes and return focus to the prior workspace. Never clear all history, drain an unrelated queue or overwrite a newer clipboard. Record anything left behind.

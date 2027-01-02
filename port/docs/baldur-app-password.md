# Programs that ask for your password

**Written, tested on a Mac, never run on the tablet. Off by default.** Switch: `baldur-app-password=1` in `baldur-boot-args`, or
`sysctl -w debug.baldur_app_password=1` while macOS runs (also in Y700.app, "Try Out").

## What is missing today

Passwords, Safari's passwords, locked notes and every program that asks through LocalAuthentication (`LAContext`) show macOS's password dialog. On this
port that dialog refuses the right password.

LocalAuthentication has the typed password checked by the key store, but only when the account's own bag of keys has a state. Ours had none to tell, so it
went the other way: it asked PAM. PAM says yes. But the dialog waits for a credential in its context, which only the key store can put there, and so it
asks again. macOS's log says it in one sentence:

    log show --last 10m --predicate 'subsystem == "com.apple.LocalAuthentication"' | grep "No SEP credentials"

(`Will verify using PAM. No SEP credentials can be added`.) Logging in, unlocking the screen, `sudo` and System Settings take other ways.

## What the switch does

- The state of an account's bag is answered (selectors 17 and 35): open, with a password.
- Selector 42 checks the password against the salted hash in the account's own record, the same check OpenDirectory makes, and only then adds the
  credential to the dialog's context.
- Only services that carry both of Apple's entitlements for it get either answer (`com.apple.keystore.device` and `com.apple.keystore.device.verify`:
  coreauthd and a few others of macOS). A program of yours cannot use it to try passwords.
- From the fifteenth wrong password in a row on, each is followed by a wait of five seconds.
- Nothing is written, and nothing of a password is kept or logged. The kernel's log tells that somebody asked and how it ended:
  `AppleKeyStore: password of user 501 asked for by a dialog: 0x0` (right) or `0xe00002ce` (wrong).

It does not need a SecureToken ([baldur-securetoken.md](baldur-securetoken.md)), which is another way to the same credential and writes to the Data volume.

## Trying it

1. Turn it on. A restart is not needed.
2. Open Passwords and type a **wrong** password: refused.
3. Type the right one: it opens.
4. Turn it off again: Passwords refuses the right one, as before.

Without a Touch ID sensor macOS asks for the password each time. That is as on a Mac mini.

## Tests

`experiments/securetoken-tests/test_app_password.py` (a Mac, a quarter of a minute, sanitizers on) runs the sources that go into the kernel: a record made
by the function that makes the tablet's account, records of every shape and 320,000 damaged ones, requests cut at every byte, who may ask, files that are
not root's, two records for one account, the waits, and the messages for AppleCredentialManager field by field.

Not proven by them: that this is the only thing the dialogs wait for.

## Sources

| What | From |
| --- | --- |
| The idea, the order of the two kinds of stored password, the credential's form | `KeyStoreStandIn.cpp` of [yzddmr6/onepluspad-2pro-macos](https://github.com/yzddmr6/onepluspad-2pro-macos), commit a0a52b6, BSD-2-Clause-Patent. Reported to work there |
| The service it extends | UniXNU, `AppleKeyStoreState`, same licence |
| The choice LocalAuthentication makes, the request, entitlements and lengths | read from macOS 27.2 and 27.3; no Apple code is included |

Code: `src/UniXNU-baldur/patches/unixnu/0015-account-password-for-dialogs.patch`, and the switch in `package/BaldurMacos27Services/AppPassword.cpp`.

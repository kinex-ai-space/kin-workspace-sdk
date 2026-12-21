# Manual device checklist

Run on a real device or simulator: iOS 17+ and Android API 24+. Tick each
platform separately. If a row fails, reopen the task that owns that part.

## Behaviour

| Check | iOS | Android |
| --- | --- | --- |
| Initialize with a wrong but well-shaped key: `invalid_key` on the first and on a repeated init | [ ] | [ ] |
| Sign in with email + code | [ ] | [ ] |
| Sign in with password | [ ] | [ ] |
| Sign in with Google | [ ] | [ ] |
| Sign in with MFA (if the account has it enabled) | [ ] | [ ] |
| The sign-in screen has no way to create an account; Google with an unknown email does not create one | [ ] | [ ] |
| Close `AuthView` with its X button, by swiping, and (Android) with back: the Future completes and it can be reopened (X button: the first Future completes with `false` and the sheet reopens on the next `presentAuth`) | [ ] | [ ] |
| Rotate the screen while `AuthView` is open: sign-in continues, it is not cancelled | n/a | [ ] |
| Kill the app and reopen it: the session is still there | [ ] | [ ] |
| Open while offline (with cache): the app is usable | [ ] | [ ] |
| First launch while offline: `isStuck` turns true, then turn the network on and foreground the app or tap Retry: it continues | [ ] | [ ] |
| The `hub-api` token has `email` and the dev kin-chat server accepts it | [ ] | [ ] |
| Sign out, also while offline: the device leaves the account, `clearLocalState` runs, the SDK still works (sign in again immediately) | [ ] | [ ] |
| Revoke the session from the Dashboard: on foreground the app goes to `signedOut` and `clearLocalState` runs | [ ] | [ ] |
| Remove the app's permission in the Hub: `noAppAccess` after the app returns to foreground | [ ] | [ ] |
| An FCM notification arrives while the app is killed: no crash, Clerk is not initialized | n/a | [ ] |

## Security

- [ ] Collect logs while running the checklist, then `grep -c eyJ` on them. Expected: `0`.
- [ ] `adb shell dumpsys package <your app package> | grep -A2 KinClerkAuthActivity`. Expected: `exported=false`.
- [ ] A token from another Clerk instance, or an expired token, is rejected by the server.

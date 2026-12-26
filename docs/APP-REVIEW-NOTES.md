# App Review notes: publik NoScroll 0.1.8 (DRAFT)

Status: draft for App Store Connect. Nobody has pasted it yet. Copy the text under "Notes" into
App Store Connect > the 0.1.8 version > App Review Information > Notes. Put the demo account in the
"Sign-in required" fields (User name, Password). Do not write the password in this file.

## What changed in 0.1.8

- The sign-in page now shows "Continue with Google" and "Continue with GitHub".
- Google and GitHub do not allow a sign-in inside an app's web view. So these two buttons open the
  system sign-in sheet (ASWebAuthenticationSession). The sheet shows only publik's own sign-in page.
- The email and password sign-in stays, under the two buttons.

## Notes (paste this text)

publik NoScroll needs a publik account. The demo account in the sign-in fields is an email and
password account. It does not use Google or GitHub.

How to sign in with the demo account:

1. Open the app. The first screen is "Sign in with publik".
2. Tap "Sign in with publik". The publik sign-in page opens inside the app.
3. Tap "Use my email and password" (under the Google and GitHub buttons).
4. Type the demo email address. Tap "Continue".
5. Type the demo password. Tap "Sign in".
6. The page closes by itself. The app shows its first screen.

About "Continue with Google" and "Continue with GitHub":

- Each button opens the system sign-in sheet. iOS first asks: "“NoScroll” Wants to Use
  “publikhq.com” to Sign In". This is the normal iOS question for ASWebAuthenticationSession.
- In the sheet, the person signs in with Google or GitHub. Then publik asks "Sign in to publik
  NoScroll?". The person taps "Continue". The sheet closes, and the sign-in page in the app
  finishes by itself.
- If the person cancels the sheet, nothing changes. The sign-in page stays open. It has its own
  Cancel link and a Close button.
- You do not need a Google or GitHub account to review the app. Use the email and password steps
  above.

The app shows no price, no plan and no purchase link. The app calls no AI model.

## Check before you paste

- The demo account can sign in with its password on https://publikhq.com (test it once).
- The "Sign-in required" box is on, with the demo email and password.
- The version is 0.1.8. The build number is the build that the upload workflow made
  (appstore-upload.yml: 100 + the run number, if no build number was given).

## iPad (0.1.9)

Text to add to the review notes in App Store Connect:

> This version adds iPad. The app works in all four orientations and in Split View. Sign-in is the
> same as on iPhone: the same demo account, inside the app. Each service opens in the app's own web
> view with the site's mobile page. There is no purchase in the app.

iPad screenshots (13-inch, 2064 x 2752): `docs/appstore/ipad-13/`.

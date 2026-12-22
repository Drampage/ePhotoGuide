# Releasing

Nothing here runs by itself: every push, upload and publication is a manual step.

## 1. Check locally

```bash
scripts/fetch-models.sh macos && scripts/package-macos.sh && macos/test.sh
python3 scripts/check-release.py                        # files Git would publish
python3 scripts/check-release.py dist/ePhotoGuide-*.zip   # archives (one at a time also works)
```

## 2. First commit and a private repository

The name and e-mail of the commit author become public with the repository. GitHub offers a no-reply address under
Settings → Emails.

```bash
git config user.name "NAME" && git config user.email "ID+LOGIN@users.noreply.github.com"
git add -A && git status --short      # read the list
git commit -m "ePhotoGuide 0.1.0"
git remote add origin git@github.com:LOGIN/ePhotoGuide.git   # an empty PRIVATE repository made on github.com
git push -u origin main
```

## 3. Windows build

The push starts [`build.yml`](../.github/workflows/build.yml). The Windows job runs the core tests, packs the app, and starts
the packed app with `--self-test` while its network is blocked: real Windows decoding of the demo photos and video,
Russian and English queries, and a screenshot of the window. Download the artifacts `windows-x64` and `windows-report`
and look at `window.png`. Private repositories have monthly limits for minutes and artifact storage.

Without a runner, do the same on any Windows 10/11 x64 PC, in PowerShell from the repository folder:

```powershell
bash scripts/fetch-models.sh windows
dotnet run --project windows/ePhotoGuide.Core.Tests -c Release
dotnet publish windows/ePhotoGuide.App -c Release -o dist/ePhotoGuide
$p = Start-Process dist/ePhotoGuide/ePhotoGuide.exe -Wait -PassThru -ArgumentList "--self-test", "$PWD\shared\search-cases.json", "$PWD\dist\report.txt", "$PWD\dist\window.png"
$p.ExitCode; Get-Content dist/report.txt      # 0 and OK
```

Then by hand: choose a folder, stop and resume, clear the index, open a video from a result, restart the app, and
check that files marked with a cloud icon in Explorer are still in the cloud afterwards.

When the manual part has passed too, change the Windows row in `README.md` and remove "Preview" from the release notes.
Until the automatic part passes, publish the macOS archive only.

## 4. Sign and notarize the macOS app

This needs a paid Apple Developer Program membership and full Xcode (`notarytool`, `stapler`). Without it the archive
stays "unsigned" and users have to allow the app by hand.

1. In Xcode → Settings → Accounts → Manage Certificates create a **Developer ID Application** certificate.
2. Choose a permanent bundle identifier that you own, for example `com.example.ephotoguide`. Changing it later makes users
   grant access to Photos and build the index again.
3. Store notarization credentials in the keychain. The command asks for an app-specific password from
   account.apple.com; never write it into a file here.

   ```bash
   xcrun notarytool store-credentials ephotoguide --apple-id APPLE_ID --team-id TEAM_ID
   ```

4. Build, sign with the hardened runtime, notarize, staple and check with Gatekeeper:

   ```bash
   BUNDLE_ID=com.example.ephotoguide SIGN_IDENTITY="Developer ID Application: NAME (TEAM_ID)" NOTARY_PROFILE=ephotoguide scripts/package-macos.sh
   ```

   The result has no "unsigned" in its name. Update the file name and step 2–3 in `README.md` and the release notes.
5. Open the archive on another Mac, downloaded through a browser, and allow access to Photos once.

The Windows archive can be signed with `signtool` and a code-signing certificate; without one SmartScreen warns users.

## 5. Draft release

```bash
cd dist && shasum -a 256 ePhotoGuide-*.zip > SHA256SUMS.txt && cd ..
git tag v0.1.0 && git push origin v0.1.0
gh release create v0.1.0 --draft --title "ePhotoGuide 0.1.0" --notes-file docs/release-notes-v0.1.0.md dist/ePhotoGuide-*.zip dist/SHA256SUMS.txt
```

Or on github.com: Releases → Draft a new release → tag `v0.1.0`, paste the notes, attach the files, **Save draft**.

## 6. Publish

1. Read the draft and download its files once more; run `scripts/check-release.py` on them.
2. Settings → General → Change visibility → Public. The whole Git history becomes public with it.
3. Open the draft and choose **Publish release**.

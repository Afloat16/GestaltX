# Access routes (hotd0g / worse_query / Auto)

GestaltX obtains device path leases through three cooperating mechanisms:

| Route | Mechanism | Reaches |
| --- | --- | --- |
| `hotd0g` | siriactionsd resolves a bookmark through the ungated `resolveBookmarkData:` method | Containers, Media, App Group parent, other bookmarkable paths |
| `worse_query` | App Group `Library/Caches` symlink + containermanagerd class 7 query | containers, App Groups, legacy paths before iOS 27.3 |
| `Auto` (default) | route chosen per path / OS with explicit fallback | all of the above |

Select the route in **About ▸ Exploit Route**. `Auto` is the default; manual modes
restrict access to the selected mechanism. Every log line is tagged with the
exploit that actually produced it (`[hotd0g]`, `[worse_query]`, `[mgcache]`,
`[device]`, `[access]`, `[group]`).

## MobileGestalt cache token

The final target is always the same type3 scope:

```
com.apple.app-sandbox.read-write
/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches
```

- **iOS 27.0.1 and older**: the App Group container's `Library/Caches` is swapped
  for a symlink to the MG Caches directory, then class 7 / part 3 is queried with
  flags `0x8100000000` (type3 + includePath). When the manual `hotd0g` route is
  selected, hotd0g first obtains read-write access to
  `/private/var/mobile/Containers/Shared/AppGroup`, then the same legacy query
  issues the MG token.
- **iOS 27.3+**: `-canonicalURLForPart:partDomain:error:` resolves the data root, so
  the legacy symlink no longer redirects the token. GestaltX uses hotd0g to grant
  the App Group parent directory, then races a single class 7 / part 3 query with
  flags `0xA300000000` (type3 + includePath + includeInfo + includeCreator),
  swapping the App Group container root to a symlink to the MG container after
  verify and before token encoding. No partDomain, class13 or hardlink is needed.

## hotd0g backend

1. Connect to `com.apple.siri.VoiceShortcuts.xpc`; the reply arity is read from
   `VCVoiceShortcutManagerXPCInterface` (27.x uses `(wrapper, replyBookmark, error)`).
2. Obtain a real FileProvider carrier bookmark (CloudDocs via the Mobile Documents
   bootstrap) or fall back to a direct bookmark/direct resolve.
3. Replace record `0x2070` with `fp:/<blob>/<provider>/<domain>/<item>`
   (an empty domain is still two slashes: `provider//item`). PhotosFileProvider
   traverses relative paths into Containers/Media; LocalStorage resolves `fid=<inode>`.
4. Consume the returned scope and verify that its resolved path equals the requested
   path before handing the handle to callers.

## Signing requirements

- Any access route needs a signed App Group (used by the legacy MG query).
- hotd0g needs `com.apple.developer.siri` or the VoiceShortcuts mach-lookup
  exception so `siriactionsd` accepts the connection.
- iOS 27.3+ MG access needs hotd0g parent access plus the single-group race.

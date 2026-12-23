# kin-workspace-sdk/go

Go SDK for apps that integrate with KiNex Workspace Hub. It depends only on the standard library and `golang-jwt/jwt/v5`; it does not use gin, a Clerk SDK or any MCP library.

The repository is public, so the module is fetched like any Go module. No token or `GOPRIVATE` is needed.

Ask for the module version, such as `@v0.5.0`, not the tag name `go/v0.5.0`: the public Go proxy refuses a tag name.

```bash
go get github.com/kinex-ai-space/kin-workspace-sdk/go@v0.5.0   # the git tag is go/v0.5.0
```

If an app set `GOPRIVATE=github.com/kinex-ai-space/*` while the repository was private, remove it: it makes Go bypass the module proxy and checksum database for this module.

| Package     | What it does                                                                                                                                                                                                                                                                                      |
| ----------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `kin`       | Contract types: `Manifest`, `Surface` (enum / text / membership / scoped_role / nested_scoped_role), `Option`, `SyncUserRequest` with decoders per kind, `SyncUserResult`, `ExistingUser`, and `Version()` (a content hash).                                                                      |
| `kinhttp`   | `http.Handler` for `GET manifest`, `GET options/*`, `POST sync-user` and `GET existing-users`. Checks the internal key (constant-time; 401, or 503 when the key is not configured), validates requests, caps body size and returns uniform JSON errors.                                           |
| `clerkauth` | Verifies Clerk RS256 JWTs from the **issuer only**, using `<issuer>/.well-known/jwks.json`, so no Clerk secret is needed. Caches keys, rotates on an unknown `kid` and checks `iss`, `exp`, `nbf` and `azp`. `Config.Leeway` (default 5s) tolerates clock skew. Includes a `net/http` middleware. |
| `actas`     | Lets the Hub act as a user, as the MCP gateway does: internal key plus `x-user-clerk-id` → your resolver → context. Your handler then serves with that user's own permissions.                                                                                                                    |
| `kintest`   | `kintest.Run(t, handler, opts)` runs the contract checks the Hub relies on.                                                                                                                                                                                                                       |
| `kinmcp`    | `kinmcp.NotifyToolsChanged(ctx, cfg)` tells the Hub, in the background on start-up, to re-read the app's MCP tools. Authenticated with the app's internal key; retries while the Hub is down; off when `HubAPIURL` is empty. |
| `integrations` | Finds the APIs other Kin apps offer (`kin.Manifest.Services`): asks the Hub `GET /kin/apps/<slug>/integrations` with the app's internal key, caches the answer, keeps the last one while the Hub is down, and builds requests that forward the person's Clerk token. |
| `orgsettings` | Company settings the Hub shares in Clerk `public_metadata.org_settings`: `FromPublicMetadata`, and `Settings.NeedsTwoStepVerification(fva)` against Clerk's `fva` claim. `clerkauth.Claims` carries `FVA` and `OrgSettings` when the `hub-api` JWT template adds `"org_settings": "{{user.public_metadata.org_settings}}"`. |
| `kinnotify` | The notification format apps send to people's KiHEY Activity: `Notification` (payload version 1), `Client.Notify`, which sends it to Kinex Event Ingestion with retries, and `Decode` for the KiHEY consumer. The categories an app sends are declared in the manifest (`kin.Manifest.Notifications`). |

## Use

```go
kinHandler := kinhttp.New(kinhttp.Config{
	InternalAPIKey: cfg.InternalAPIKey,
	Prefix:         "/api/v1/kin",
	Manifest:       app.Manifest,                        // func(ctx) (kin.Manifest, error)
	SyncUser:       app.SyncUser,                        // func(ctx, kin.SyncUserRequest) (kin.SyncUserResult, error)
	Options:        map[string]kinhttp.OptionsFunc{"options/properties": app.PropertyOptions},
	ExistingUsers:  app.ExistingUsers,                   // optional
})
router.Any("/api/v1/kin/*path", gin.WrapH(kinHandler))   // gin; with net/http: mux.Handle("/api/v1/kin/", kinHandler)

mcp := actas.Handler(actas.Config{InternalAPIKey: cfg.InternalAPIKey, Resolve: app.ResolveHubUser}, mcpHTTPHandler)
router.Any("/api/v1/kin/mcp", gin.WrapH(mcp))

verifier, _ := clerkauth.NewVerifier(clerkauth.Config{Issuer: cfg.ClerkIssuer, AuthorizedParties: []string{cfg.WebOrigin}})
claims, err := verifier.Verify(ctx, bearerToken)          // or clerkauth.Middleware(verifier)
```

### Telling the Hub about new MCP tools

Call once on start-up, after the MCP server is set up. Each deploy restarts the app, so the Hub re-reads the tools right after it; it changes nothing when they are the same.

```go
kinmcp.NotifyToolsChanged(ctx, kinmcp.Config{
	HubAPIURL:      cfg.WorkspaceAPIURL, // e.g. https://workspace-api.dev.kinhotel.com; empty = off
	AppSlug:        "NEXUS",
	InternalAPIKey: cfg.InternalAPIKey,
})
```

### Offering and calling services between apps

An app declares the APIs other Kin apps may call in its manifest. Paths are relative to the app's `apiUrl`; include `Services` in what `kin.Version` hashes.

```go
manifest.Services = map[string]kin.Service{
	"tasks": {
		Version: 1,
		Auth:    kin.AuthClerkBearer, // callers forward the person's Clerk session token
		Endpoints: map[string]string{
			"myTasks":    "GET /me/tasks",
			"updateTask": "PATCH /tasks/{id}",
		},
	},
}
```

Another app finds and calls it through the Hub. The call runs with the person's own access in the other app.

```go
apps := integrations.New(integrations.Config{
	HubAPIURL:      cfg.WorkspaceAPIURL,
	AppSlug:        "KIHEY",
	InternalAPIKey: cfg.InternalAPIKey,
	// Optional: used while the Hub has never answered (e.g. down at start-up).
	Fallback: []integrations.App{{Slug: "NEXUS", APIBase: os.Getenv("NEXUS_API_URL"), Services: nexusServices}},
})
tasks, err := apps.Service(ctx, "nexus", "tasks")         // integrations.ErrNotOffered if Nexus offers none
req, err := tasks.NewRequest(ctx, "myTasks", nil, nil, clerkToken)
res, err := http.DefaultClient.Do(req)
```

### Applying `sync-user`

Your `SyncUser` function must handle the request according to its shape:

- `req.IsRevoke()`: `revoke_all`, or `isActive=false`. Deactivate the user and remove their access.
- `req.IsStatusOnly()`: `isActive=true` with **no** `assignments`. The Hub sends this to re-enable a user. Reactivate them and **do not touch grants**.
- Otherwise: make the user's grants equal to `assignments`. A surface missing from the map means "no grants of that kind". Decode each surface with `req.Enum`, `req.Membership`, `req.MirrorGroups`, `req.ScopedRoles` or `req.NestedScopedRoles`. A malformed surface returns `kin.ErrInvalidRequest` (400).

The Hub retries this call, so it must be idempotent. Wrap `kin.ErrConflict` to answer 409 (for example, when an email matches several users).

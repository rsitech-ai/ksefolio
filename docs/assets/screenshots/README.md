# Screenshot evidence

The screenshots in this directory are product documentation, not production
records. They were captured from the iOS Simulator on 2026-07-23 against the
local Compose stack with a synthetic organization named `KSeFolio Demo`.

| File | Screen | What it demonstrates |
|---|---|---|
| `overview-ios.png` | Overview | Successful enrollment, organization selection, and an empty financial dashboard |
| `ksef-connections-ios.png` | Settings → KSeF Connections | The no-credential state and the product's server-side private-key custody boundary |

No taxpayer identifiers, real invoices, production KSeF credentials, private
keys, access tokens, or personal financial data appear in these images.

Capture procedure:

1. Start the local Compose stack and bootstrap a synthetic organization.
2. Build and run `KSeFolioiOS` on the iPhone Simulator.
3. Enroll with the one-time local development token.
4. Capture the app viewport with the simulator screenshot tool.
5. Inspect the resulting PNG at its original resolution before committing it.

Regenerate these files whenever the documented screens materially change.

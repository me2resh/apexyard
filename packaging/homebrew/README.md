The tap repository is me2resh/homebrew-tap.
Users install with `brew install me2resh/tap/apexyard`. Homebrew adds the `homebrew-` prefix.
After each release, copy the stamped apexyard.rb from the release assets into the Formula directory of the tap.
Set the release tag, version, and archive checksum before publication.
Test the formula before the owner publishes the tap.

Homebrew installs jq and gh as dependencies.
The formula sets `APEXYARD_INSTALL_CHANNEL` to `brew` on each run.
For other paths, `apexyard doctor` offers missing-tool installs after an explicit yes.
Non-interactive runs install nothing and print the required commands.

`apexyard init` sends one anonymous install event to `https://apexyard.ai/i`.
Set `APEXYARD_TELEMETRY=0` to disable the ping.

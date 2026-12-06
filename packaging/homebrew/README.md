The owner can create the me2resh/tap repository later.
Copy apexyard.rb into its Formula directory.
Set the release tag, version, and archive checksum before publication.
Test the formula before the owner publishes the tap.

Homebrew installs jq and gh as dependencies.
The formula sets `APEXYARD_INSTALL_CHANNEL` to `brew` on each run.
For other paths, `apexyard doctor` offers missing-tool installs after an explicit yes.
Non-interactive runs install nothing and print the required commands.

`apexyard init` sends one anonymous install event to `https://apexyard.ai/i`.
Set `APEXYARD_TELEMETRY=0` to disable the ping.

# Risk assessment

Changes to `.github/workflows/` are high risk under the project policy. Review covered runner ownership, pull-request credentials, simulator SDK matching, and separation of tests from device signing. Public CI uses the read-only token and sample app configuration. Device registration requires a private repository and a successful visibility lookup.

The owner explicitly approved making the existing GitHub repository public and moving iOS tests to hosted Macs. GitHub confirmed the visibility change and reported zero self-hosted runners.

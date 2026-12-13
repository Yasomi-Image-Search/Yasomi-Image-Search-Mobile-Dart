# Reporting content at the original source

The viewer and image context menu expose **Report content** / **Report content at source**.
The confirmation names the original site's host, shows its complete validated URL,
and explains that the site's reporting or contact tools may require signing in.
Only explicit confirmation opens that page in the system browser. Yasomi never
submits a report, fabricates a reporting API or presents a successful browser
launch as a completed report. Cancel and unavailable-browser outcomes remain distinct.

The link uses the currently selected result's original source page, including
when navigating to another result in the viewer. Invalid, local-address,
non-HTTPS, userinfo-bearing and over4096-character links are not offered for reporting.
No report text, credential, screenshot or metadata payload is sent by Yasomi.
This does not promise that every third-party site exposes a reporting facility;
its own contact/reporting options and access rules govern the next step.

Focused widget tests exercise real viewer, secondary-click and long-press actions,
confirmation/cancellation, current-source navigation, browser-launch failure and
unsafe-link disabling. Browser calls are intercepted in deterministic tests;
this is not a real third-party report submission or approved-account claim.
All tests and formatters run on GitHub Actions.
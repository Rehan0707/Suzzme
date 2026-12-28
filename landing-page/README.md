# Suzzme website

Run the static site from this directory:

```sh
python3 -m http.server 4173 --bind 127.0.0.1
```

Open http://127.0.0.1:4173/. All assets are local. The demo uses fictional data and does not require credentials or connected accounts.

The landing page includes the sample Daily Summary, Mac and iPhone previews, availability, FAQ, and links to the privacy and support pages. The hero honors reduced motion and offers pause and replay. The interactive device previews are browser demonstrations.

## Production handoff

- Serve the site over HTTPS on the chosen domain. Publish the HTML files, CSS, JavaScript, favicon, robots file, and assets referenced by the site. Configure the host to serve `404.html` with HTTP 404. Exclude the planning documents, source artwork, and standalone preview captures.
- Add the final HTTPS URLs to the homepage canonical and Open Graph metadata. Set a public social preview image and publish a sitemap for the homepage, privacy page, and support page. Check those URLs after deployment.
- Review the privacy page against the final hosting setup and the native app's actual distribution data flows. Add the owner's approved private support and privacy contact. The existing support link goes to public GitHub issues.
- Once distribution is accepted, add the verified Mac download or storefront and iPhone App Store URLs to Availability. Use the [native release handoff](../Suzzme/Release/README.md) for signing, notarization, and platform acceptance.

# Images and video

How images and video are found, understood and credited. Google Images, video
results and Discover are separate entry points to a site; none of the checks
here is a ranking promise.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| MD-01 | Every content image has an `alt` attribute that says what it shows; a decorative image has `alt=""`. Google: "The most important attribute when it comes to providing more metadata for an image is the alt text", and "Avoid filling alt attributes with keywords". Google also uses the `alt` of a linked image as that link's anchor text | The sample warns on images with no `alt` attribute on indexable pages (it cannot judge whether the text is right: read a sample) |
| MD-02 | Content images are `<img>` elements (inside `<picture>` or not) with a `src`: "Google can find images in src attribute of <img> element … Google doesn't index CSS images". A responsive image keeps a plain `src`: "some browsers and crawlers don't understand" `srcset` and `<picture>`, "We recommend that you always specify a fallback URL using the src attribute" | Grep templates for hero and product images set as `background-image`; view source for `<img>` without `src` (lazy-loaders that keep the URL in `data-src` only) |
| MD-03 | File names describe the image ("my-new-black-kitten.jpg is better than IMG00023.JPG"), and the format is one Google Search supports in `src`: BMP, GIF, JPEG, PNG, WebP, SVG, AVIF | List image URLs on key templates; uploaded files named by a camera or a hash on pages that want image traffic are the finding |
| MD-04 | An image sitemap is used only where discovery needs it (images loaded by script, images on a CDN host), with the tags Google still reads: `<image:image>` and `<image:loc>`, at most 1,000 images per `<url>`. Caption, title, geo-location and licence tags were deprecated in 2022 and have no effect | Read the sitemap; an image sitemap is optional, so its absence alone is not a finding |
| MD-05 | Each video that should be found has a watch page: "The watch page must be indexed. … The video must be embedded on a watch page. The video can't be hidden behind other elements." A watch page's main purpose is that one video. The video sits in a `<video>`, `<embed>`, `<iframe>` or `<object>` element present in the HTML without a tap or swipe, and has "a valid thumbnail that's available at a stable URL" | Open the page with scripts on and off; a video that mounts only after a click on a poster image is not found. Search Console's Video indexing report lists the reason per page |
| MD-06 | Video metadata is supplied one of the three ways Google reads it: `VideoObject` structured data (with `contentUrl` for the file or `embedUrl` for the player), a video sitemap, or Open Graph video tags | View source on a watch page; the Rich Results Test for `VideoObject` |
| MD-07 | The image pipeline keeps rights metadata: Google extracts IPTC Creator, Credit Line and Copyright Notice and shows them with the image, and recommends that sites "keep the IPTC fields creator, credit line, and copyright notice". The licensable badge needs the IPTC Web Statement of Rights or `ImageObject` markup with one of `creator`, `creditText`, `copyrightNotice`, `license` | Download a published image and read its metadata (`exiftool`); an optimizer or CDN that strips all metadata removes the credit |
| MD-08 | Images made with generative AI keep their IPTC Digital Source Type (`trainedAlgorithmicMedia`, `compositeWithTrainedAlgorithmicMedia`, `compositeSynthetic`, `algorithmicMedia` are the values Google reads). For a shop this is a Merchant Center requirement: "All images created using generative AI must contain meta data indicating that the image was AI-generated" | Read the metadata of AI-made images as published; never add the label to an image that is not AI-made, and never invent one (operating principle 4) |

Performance rules for images (size, formats, `sizes`, the LCP image) are
PF-04 to PF-07. Social preview images are TS-17.

## Sources

Google pages read 2026-12-02 by a researcher quoting raw page text. A statement
older than six months is re-opened before it decides a blocking or serious finding (this
skill's working rule).

- Images: https://developers.google.com/search/docs/appearance/google-images
- Image sitemaps, and the 2022 tag removal: https://developers.google.com/search/docs/crawling-indexing/sitemaps/image-sitemaps and https://developers.google.com/search/blog/2022/05/spring-cleaning-sitemap-extensions
- Video: https://developers.google.com/search/docs/appearance/video
- Image rights metadata and Digital Source Type: https://developers.google.com/search/docs/appearance/structured-data/image-license-metadata
- Merchant Center, AI-generated content: https://support.google.com/merchants/answer/14743464
- Linked images and anchor text: https://developers.google.com/search/docs/crawling-indexing/links-crawlable

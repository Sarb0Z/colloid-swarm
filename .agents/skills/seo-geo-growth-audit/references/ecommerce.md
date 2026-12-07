# Online shops

For sites that sell products. Product results in Google come from two places,
the page's markup and Merchant Center product data, and Google documents the
markup in two classes with different rules. Start by deciding which class each
template belongs to.

## Checks

| ID | Check | Verify by |
|----|-------|-----------|
| EC-01 | Each product template uses the markup class that fits it. "Merchant listings: For pages where customers can purchase products from you." "Product snippets: For product pages where people can't directly purchase the product" (reviews, comparisons, affiliate pages). Marking up for merchant listings also makes a page eligible for product snippets | Ask of each template: can the visitor buy here? Then read its `Product` JSON-LD |
| EC-02 | A page that sells the product meets the merchant-listing requirements: `name`, `image`, and `offers` holding one `Offer` ("merchant listings require an Offer as the merchant has to be the seller", so not `AggregateOffer`) with a `price` (or `priceSpecification.price`) "greater than zero" and a `priceCurrency` "in three-letter ISO 4217 format"; `availability` is recommended | The Rich Results Test on one product per template; grep the schema builder for `AggregateOffer`, for prices rendered with a currency sign inside the number, and for free or zero-price items |
| EC-03 | A page that does not sell the product meets the product-snippet requirement: `name`, plus "either review or aggregateRating or offers" | The same test; an editorial review page with a bare `Product` node earns nothing |
| EC-04 | Product markup is in the served HTML. Google: "dynamically-generated markup can make Shopping crawls less frequent and less reliable, which can be an issue for fast-changing content like product availability and price" | `curl` a product page and look for the `Product` block without running scripts (SD-09) |
| EC-05 | Price and availability agree everywhere they are stated: the visible page, the markup, and the Merchant Center feed where one exists. This skill's working rule, checked because the three are usually built by different code | Compare the three for five products, one of them on sale and one out of stock |
| EC-06 | Variants (size, colour) are described as a group: "use the ProductGroup class with associated properties variesBy, hasVariant, and productGroupID", and each variant that has its own URL is a `Product` with its own offer | Read the markup of a product with variants; a single `Product` whose price is a range, or five identical nodes, is the finding |
| EC-07 | The return policy is stated once for the business: `MerchantReturnPolicy` "nested under the Organization structured data type using the hasMerchantReturnPolicy property", on one page ("You don't need to include it on every page of your site"); a product that differs carries its own under its `Offer` | Grep for `hasMerchantReturnPolicy`; compare with the returns page text |
| EC-08 | Filter and sort URLs are controlled. For filter URLs that should not be crawled, Google's first method is "Use robots.txt to disallow crawling of faceted navigation URLs"; it calls canonical and `nofollow` "generally less effective in the long term". For filter pages that should rank, the URL is clean and linked. A filter combination with no results answers 404 (TS-16). Do not pair `noindex` with a canonical to the clean listing: one signal per page (TS-15) | List the parameters the listing templates produce; read robots.txt for them; request a combination with no results and read the status |
| EC-09 | Listings paginate with real links: each page has its own URL and its own canonical ("Don't use the first page of a paginated sequence as the canonical page"), and links to the next "using <a href> tags", because "Google's crawlers don't 'click' buttons". A load-more button or infinite scroll keeps those links underneath | `curl` page 2 of a category; read its canonical and its links (TS-16) |
| EC-10 | Every product is reachable through `<a href>` links from a category or listing page, and every category from the navigation (TS-40). Google: "Every page you care about should have a link from at least one other page on your site" | Compare the product URLs in the sitemap with the URLs linked from listing pages in the sample |
| EC-11 | Reviews shown in markup are real and on the page: review content is "readily available to users from the marked-up page", ratings come from the review data (SD-04), and a shop's own business rating is not marked up for stars (LO-06). Product reviews of the shop's products stay eligible | Trace `aggregateRating` to its data source; find the same reviews on the page |
| EC-12 | AI-generated product images and text are labelled for Merchant Center: images keep the IPTC Digital Source Type (MD-08), and titles and descriptions made with generative AI are sent in the structured title and description attributes with the trained-algorithmic-media value | Ask how product images and copy are made; read a published image's metadata and the feed |
| EC-13 | The catalogue has a clear hierarchy: each product has one primary category path, its breadcrumb (TS-58) follows that path, categories are linked from the main navigation, and a product reachable under several categories canonicalises to the one path. Google's ecommerce structure guidance asks for a simple, crawlable structure with links to every product (EC-10). Working rule for the single primary path | The route table against the category tree; a sampled product reached through two categories |

Facet and filter URLs follow Google's faceted-navigation page (EC-08), not a blanket noindex: filter URLs that should not be indexed are kept out of the crawl with robots.txt rules, or made unreachable, because Google must crawl a page to see its `noindex`; a combination with results that is worth a search is a landing page of its own with a clean URL.

Google states no rule here for products that are out of stock or discontinued;
handle a removed product by TS-24 (a redirect to its successor, or 410).

## Sources

Read 2026-12-03 by the lead as raw page text unless noted. A statement older
than six months is re-opened before it decides a blocking or serious finding (this skill's
working rule).

- Product markup classes (updated 2025-12-10): https://developers.google.com/search/docs/appearance/structured-data/product
- Merchant listings (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/merchant-listing
- Product snippets (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/product-snippet
- Variants (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/product-variants
- Return policy (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/return-policy
- Review snippets (updated 2026-09-08): https://developers.google.com/search/docs/appearance/structured-data/review-snippet
- Filter URLs (read 2026-12-02): https://developers.google.com/crawling/docs/faceted-navigation
- Pagination (read 2026-12-02 by a researcher): https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading
- Crawlable links (read 2026-12-02): https://developers.google.com/search/docs/crawling-indexing/links-crawlable
- Merchant Center, AI-generated content (read 2026-12-02 by a researcher): https://support.google.com/merchants/answer/14743464

Not read for this file: Merchant Center's landing-page price and availability
rules, and Google's shipping-policy markup page.

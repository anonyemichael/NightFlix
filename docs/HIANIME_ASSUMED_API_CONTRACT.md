# HiAnime Adapter — Assumed API Contract

> **Status: invented integration contract, not a verified HiAnime API.**
>
> These routes and JSON shapes are a proposed contract for the NightFlix adapter.
> They do not claim that HiAnime operates these endpoints. The API host must be
> replaced only when a real, documented and authorized service is available.

## Base URL

`https://api.example.invalid` (reserved placeholder; it will not resolve).

The adapter receives absolute `searchEndpoint` and `resolveEndpoint` URIs in
`HttpHiAnimeApi`, so a real deployment can be configured without changing the
adapter implementation.

## 1. Catalogue search

`GET /v1/catalog/search?q={encodedQuery}`

Headers:

- `Accept: application/json`

Example response:

```json
{
  "results": [
    {
      "id": "catalogue-item-123",
      "title": "Example Series",
      "description": "A short catalogue synopsis.",
      "poster": "https://images.example.invalid/posters/123.jpg"
    }
  ]
}
```

Rules:

- `results` is an array.
- Each item must have a non-empty string `id` and `title`.
- `description` and `poster` are optional strings.
- Poster URLs are display metadata only; they are not playback sources.

## 2. Authorized source resolution

`POST /v1/catalog/resolve`

Headers:

- `Accept: application/json`
- `Content-Type: application/json`

Request:

```json
{
  "id": "catalogue-item-123"
}
```

Example response:

```json
{
  "authorized": true,
  "title": "Example Series",
  "url": "https://media.example.invalid/authorized/example.m3u8",
  "mimeType": "application/vnd.apple.mpegurl",
  "headers": {}
}
```

Rules:

- The response must set `authorized` to the boolean `true`.
- `url` must be an absolute HTTPS URL without embedded credentials.
- Its hostname must exactly match one of the configured `allowedMediaHosts`.
- `title` must be a non-empty string.
- `mimeType` and `headers` are optional.
- The API must return only media the caller is authorized to access. It must
  not require the client to scrape player pages, extract hidden URLs, or bypass
  access controls.

## 3. Error responses

Non-2xx status codes are treated as request failures. The adapter maps network
failures and timeouts to stable, sanitized integration errors. A successful
HTTP response with invalid JSON or missing required fields is treated as a
malformed response. A missing/false `authorized` field or a source host outside
the exact allowlist is rejected.

## 4. NightFlix configuration example

The following is illustrative only; the `.invalid` domain is intentionally
non-routable:

```dart
final api = HttpHiAnimeApi(
  searchEndpoint: Uri.parse(
    'https://api.example.invalid/v1/catalog/search',
  ),
  resolveEndpoint: Uri.parse(
    'https://api.example.invalid/v1/catalog/resolve',
  ),
  allowedMediaHosts: {'media.example.invalid'},
);

final adapter = HiAnimeAdapter(
  api: api,
  documentationUrl: 'https://docs.example.invalid/hianime-api',
  allowedMediaHosts: {'media.example.invalid'},
);
```

Before connecting a real provider, replace the placeholder configuration with
the provider's actual API documentation, endpoint URLs, response schema and
documented media hostnames. Do not point this contract at an unrelated website
or guess undocumented routes.

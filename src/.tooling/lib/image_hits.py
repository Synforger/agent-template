"""公開の画像の検索 (Wikimedia Commons の API) に渡す URL を組み、返った JSON から画像の候補を読む。

file にも網にも触らない判定だけの file で、呼ぶのは work/find_image.py。鍵の要らない API で、検索は File の名前空間
(画像・図の file) だけを引く。縮めた絵の幅は頼んだ幅と同じとは限らない (API が決まった大きさに丸める) ので、返った幅を
そのまま持つ。画像でない file (PDF・動画・音) は候補から外す。
"""

from dataclasses import dataclass
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

API_URL = "https://commons.wikimedia.org/w/api.php"
FILE_NAMESPACE = 6
IMAGE_MIME_HEAD = "image/"
TRACKING_PREFIX = "utm_"
FILE_PREFIX = "File:"


@dataclass(frozen=True)
class ImageHit:
    """画像の候補 1 件。"""

    title: str
    image_url: str
    width: int
    license: str
    page_url: str


def search_url(words: str, *, count: int, width: int) -> str:
    """`words` で File の名前空間を引き、縮めた絵の URL・ライセンス・出どころのページを返させる API の URL。"""
    query = {
        "action": "query",
        "format": "json",
        "formatversion": "2",
        "generator": "search",
        "gsrsearch": words,
        "gsrnamespace": str(FILE_NAMESPACE),
        "gsrlimit": str(count),
        "prop": "imageinfo",
        "iiprop": "url|extmetadata|mime",
        "iiurlwidth": str(width),
        "iiextmetadatafilter": "LicenseShortName",
        "maxlag": "5",
    }
    return f"{API_URL}?{urlencode(query)}"


def read_hits(response: dict) -> list[ImageHit]:
    """API の応答から、検索の順に画像の候補を返す。候補が無ければ空。"""
    pages = sorted(response.get("query", {}).get("pages", []), key=lambda page: page.get("index", 0))
    hits: list[ImageHit] = []
    for page in pages:
        info = (page.get("imageinfo") or [{}])[0]
        if not str(info.get("mime", "")).startswith(IMAGE_MIME_HEAD) or not info.get("thumburl"):
            continue
        license_name = info.get("extmetadata", {}).get("LicenseShortName", {}).get("value", "")
        hits.append(
            ImageHit(
                title=str(page.get("title", "")).removeprefix(FILE_PREFIX),
                image_url=_without_tracking(info["thumburl"]),
                width=int(info.get("thumbwidth") or 0),
                license=license_name or "ライセンス不明",
                page_url=info.get("descriptionurl", ""),
            )
        )
    return hits


def markdown_lines(hit: ImageHit) -> list[str]:
    """返事にそのまま置ける 2 行: 画像と、その下の出どころ (題・ライセンス・ページ)。"""
    return [f"![{hit.title}]({hit.image_url})", f"出どころ: {hit.title} ({hit.license}) {hit.page_url}"]


def _without_tracking(url: str) -> str:
    """URL から、出どころの印 (`utm_` の引数) だけを外す。"""
    parts = urlsplit(url)
    kept = [(key, value) for key, value in parse_qsl(parts.query, keep_blank_values=True) if not key.startswith(TRACKING_PREFIX)]
    return urlunsplit(parts._replace(query=urlencode(kept)))

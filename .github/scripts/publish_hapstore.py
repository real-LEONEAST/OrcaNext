#!/usr/bin/env python3
"""Publish a GitHub Release package update to HAP Store via its Open API."""

from __future__ import annotations

import argparse
import fnmatch
import http.client
import json
import os
from pathlib import Path
import re
import sys
from typing import Any
import uuid


HOST = "www.sydxky.cn"
KEY_PAGE = f"https://{HOST}/api-open/"
ENDPOINT = "/api-open/upload_hap.php"
USER_AGENT = "HAP-Store-CLI/1.0"
CHUNK_SIZE = 1024 * 1024
MAX_FILE_SIZE = 2 * 1024**3
MAX_NOTES_LENGTH = 10000
REQUEST_TIMEOUT = 660
ALLOWED_EXTENSIONS = {".hap", ".app", ".hsp"}
API_KEY_PATTERN = re.compile(r"hso_[0-9a-f]{64}")
BEARER_REDACT_PATTERN = re.compile(r"(?i)(Bearer\s+)[^\s\"']+")
KEY_REDACT_PATTERN = re.compile(r"hso_[0-9a-fA-F]{8,}")


def sanitize_text(text: str, api_key: str | None = None) -> str:
    """Redact API keys and Bearer tokens from any diagnostic text."""
    sanitized = str(text)
    if api_key:
        sanitized = sanitized.replace(api_key, "[REDACTED]")
    sanitized = BEARER_REDACT_PATTERN.sub(r"\1[REDACTED]", sanitized)
    sanitized = KEY_REDACT_PATTERN.sub("[REDACTED]", sanitized)
    return sanitized


def read_api_key() -> str:
    """Read and validate HAPSTORE_API_KEY without ever exposing its value."""
    key = os.environ.get("HAPSTORE_API_KEY", "").strip()
    if not key:
        raise ValueError(f"缺少 HAPSTORE_API_KEY 环境变量。请在 {KEY_PAGE} 生成开放 API 密钥并配置到 GitHub Secrets。")
    if not API_KEY_PATTERN.fullmatch(key):
        raise ValueError(f"HAPSTORE_API_KEY 格式无效。请使用 {KEY_PAGE} 提供的开放 API 密钥。")
    return key


def parse_app_id(raw_id: str) -> int:
    """Validate and parse HAPSTORE_APP_ID as a positive integer."""
    raw = str(raw_id).strip()
    if not raw.isascii() or not raw.isdigit():
        raise ValueError("HAPSTORE_APP_ID 未配置或无效（需为正整数）。")
    app_id = int(raw)
    if app_id < 1:
        raise ValueError("HAPSTORE_APP_ID 未配置或无效（需为正整数）。")
    return app_id


def read_notes_file(path: Path | None) -> str | None:
    """Read a UTF-8 Markdown release notes file; return None when omitted or empty."""
    if path is None:
        return None
    with path.open(encoding="utf-8-sig") as file:
        content = file.read(MAX_NOTES_LENGTH + 1)
    if len(content) > MAX_NOTES_LENGTH:
        raise ValueError(f"{path.name} 超过 {MAX_NOTES_LENGTH} 字。")
    normalized = content.strip()
    return normalized or None


def prepare_release_notes(
    body: str | None,
    release_url: str = "",
    max_length: int = MAX_NOTES_LENGTH,
) -> str:
    """Normalize Release notes and truncate with a Release link if exceeding max_length."""
    if body is None:
        return ""
    text = body.replace("\r\n", "\n").replace("\r", "\n").strip()
    if not text or len(text) <= max_length:
        return text
    url = release_url.strip()
    if url:
        suffix = f"\n\n...（更新说明已截断，完整内容请查看：{url}）"
    else:
        suffix = "\n\n...（更新说明已截断）"
    budget = max_length - len(suffix)
    if budget <= 0:
        return suffix[:max_length]
    return text[:budget].rstrip() + suffix


def select_release_asset(release_data: dict[str, Any], asset_pattern: str = "*.hap") -> tuple[str, str]:
    """Validate a Release JSON payload and select exactly one matching asset name."""
    if not isinstance(release_data, dict):
        raise ValueError("Release 元数据格式无效。")
    if release_data.get("isDraft"):
        raise ValueError("跳过草稿 Release（draft），不支持自动同步到 HAP Store。")
    if release_data.get("isPrerelease"):
        raise ValueError("跳过预发布 Release（prerelease），不支持自动同步到 HAP Store。")

    tag_name = str(release_data.get("tagName") or "").strip()
    if not tag_name or "\r" in tag_name or "\n" in tag_name:
        raise ValueError("Release 缺少有效的 tagName。")

    pattern = (asset_pattern or "").strip() or "*.hap"
    raw_assets = release_data.get("assets") or []
    if not isinstance(raw_assets, list):
        raise ValueError("Release assets 字段格式无效。")

    asset_names: list[str] = []
    for item in raw_assets:
        if isinstance(item, dict) and item.get("name"):
            asset_names.append(str(item["name"]))

    matches = [name for name in asset_names if fnmatch.fnmatchcase(name, pattern)]
    if len(matches) == 0:
        available = "、".join(asset_names) if asset_names else "（无附件）"
        raise ValueError(
            f"Release {tag_name} 中未找到匹配模式 {pattern!r} 的附件。当前附件：{available}。"
        )
    if len(matches) > 1:
        matched = "、".join(matches)
        raise ValueError(
            f"Release {tag_name} 中匹配模式 {pattern!r} 的附件不止 1 个（{matched}）。"
            "请通过 GitHub Variable HAPSTORE_ASSET_PATTERN 指定更精确的匹配模式。"
        )

    selected = matches[0]
    if selected in {".", ".."} or any(ch in selected for ch in ("/", "\\", "\r", "\n")):
        raise ValueError(f"Release 附件名不合法：{selected!r}。")
    return tag_name, selected


def validate_package(package: Path) -> tuple[str, int]:
    """Validate package path, allowed extension, and file size limits."""
    extension = package.suffix.lower()
    if extension not in ALLOWED_EXTENSIONS or not package.is_file():
        raise ValueError("请选择有效的 .hap、.app 或 .hsp 安装包文件。")
    size = package.stat().st_size
    if not 0 < size <= MAX_FILE_SIZE:
        raise ValueError("安装包大小超出 2 GiB，或文件为空。")
    return extension, size


def multipart_fields(boundary: str, fields: dict[str, Any], extension: str) -> tuple[bytes, bytes]:
    """Build multipart/form-data preamble and closing boundary matching HAP Store CLI."""
    preamble = bytearray()
    for name, value in fields.items():
        if value is not None:
            preamble.extend(
                f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n'.encode("utf-8")
            )
            preamble.extend(str(value).encode("utf-8"))
            preamble.extend(b"\r\n")
    preamble.extend(
        (
            f'--{boundary}\r\nContent-Disposition: form-data; name="hap_file"; '
            f'filename="package{extension}"\r\nContent-Type: application/octet-stream\r\n\r\n'
        ).encode("utf-8")
    )
    return bytes(preamble), f"\r\n--{boundary}--\r\n".encode("utf-8")


def _extract_error_detail(data: dict[str, Any]) -> str:
    parts: list[str] = []
    message = data.get("message")
    if isinstance(message, str) and message.strip():
        parts.append(message.strip())
    detail = data.get("detail")
    if isinstance(detail, str) and detail.strip():
        parts.append(detail.strip())
    errors = data.get("errors")
    if isinstance(errors, (list, dict)) and errors:
        parts.append(json.dumps(errors, ensure_ascii=False))
    return "；".join(parts)


def verify_api_key(key: str) -> None:
    """Verify the HAP Store API key via HEAD (expects HTTP 204)."""
    headers = {"Authorization": f"Bearer {key}", "User-Agent": USER_AGENT}
    connection = http.client.HTTPSConnection(HOST, timeout=REQUEST_TIMEOUT)
    try:
        connection.request("HEAD", ENDPOINT, headers=headers)
        response = connection.getresponse()
        response.read(CHUNK_SIZE)
        status = response.status
    finally:
        connection.close()

    if status == 204:
        return
    if status in {401, 403}:
        raise ValueError(f"密钥无效或已停用（HTTP {status}）。请检查 {KEY_PAGE}。")
    raise ValueError(f"密钥校验失败（HTTP {status}，期望 204）。请稍后重试。")


def upload_update(
    key: str,
    app_id: int,
    package: Path,
    update_notes: str | None,
) -> dict[str, Any]:
    """Upload a package update to HAP Store using 1 MiB streaming multipart POST."""
    if update_notes is not None and len(update_notes) > MAX_NOTES_LENGTH:
        raise ValueError(f"更新说明超过 {MAX_NOTES_LENGTH} 字。")

    extension, _ = validate_package(package)
    fields: dict[str, Any] = {"operation": "update", "id": app_id}
    if update_notes:
        fields["update_notes"] = update_notes

    boundary = uuid.uuid4().hex
    prefix, suffix = multipart_fields(boundary, fields, extension)
    headers = {
        "Authorization": f"Bearer {key}",
        "User-Agent": USER_AGENT,
        "Content-Type": f"multipart/form-data; boundary={boundary}",
    }

    connection = http.client.HTTPSConnection(HOST, timeout=REQUEST_TIMEOUT)
    try:
        with package.open("rb") as stream:
            remaining = os.fstat(stream.fileno()).st_size
            if not 0 < remaining <= MAX_FILE_SIZE:
                raise ValueError("安装包大小超出 2 GiB，或文件为空。")
            headers["Content-Length"] = str(len(prefix) + remaining + len(suffix))
            connection.request("POST", ENDPOINT, headers=headers)
            connection.send(prefix)
            while remaining:
                chunk = stream.read(min(CHUNK_SIZE, remaining))
                if not chunk:
                    raise ValueError("上传时安装包被修改，请重新运行。")
                connection.send(chunk)
                remaining -= len(chunk)
            connection.send(suffix)

        response = connection.getresponse()
        status = response.status
        raw_body = response.read(CHUNK_SIZE)
    finally:
        connection.close()

    if status in {401, 403}:
        raise ValueError(f"密钥无效、已停用或账号受限（HTTP {status}）。请检查 {KEY_PAGE}。")

    try:
        data = json.loads(raw_body.decode("utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError):
        if status == 404:
            raise ValueError("无法更新该投稿（HTTP 404）。请核对 HAPSTORE_APP_ID 及密钥所属账号。") from None
        if status == 422:
            raise ValueError("投稿内容或安装包未通过校验（HTTP 422）。") from None
        raise ValueError(f"HAP Store 返回 HTTP {status}，请稍后重试。") from None

    if not isinstance(data, dict) or status != 200 or data.get("status") != "success":
        detail = sanitize_text(_extract_error_detail(data), key) if isinstance(data, dict) else ""
        if status == 404:
            base = "无法更新该投稿（HTTP 404），请核对 HAPSTORE_APP_ID 及密钥所属账号"
            raise ValueError(f"{base}：{detail}" if detail else f"{base}。")
        if status == 422:
            base = "投稿内容或安装包未通过校验（HTTP 422）"
            raise ValueError(f"{base}：{detail}" if detail else f"{base}。")
        raise ValueError(f"HTTP {status} {detail}".strip())

    return data


def format_review_status(raw_status: Any) -> str:
    """Format HAP Store review status code (0=待审核, 1=已上架)."""
    if raw_status is None:
        return "未知"
    status_str = str(raw_status).strip()
    if status_str == "0":
        return "0 (待审核)"
    if status_str == "1":
        return "1 (已上架)"
    return status_str or "未知"


def format_file_size(size_bytes: int) -> str:
    """Format byte size into a compact human-readable string."""
    if size_bytes >= 1024**2:
        return f"{size_bytes / (1024**2):.2f} MiB ({size_bytes} bytes)"
    if size_bytes >= 1024:
        return f"{size_bytes / 1024:.2f} KiB ({size_bytes} bytes)"
    return f"{size_bytes} bytes"


def _first_present(sources: list[dict[str, Any]], keys: tuple[str, ...]) -> Any:
    for source in sources:
        for key in keys:
            if key in source and source[key] is not None and source[key] != "":
                return source[key]
    return None


def extract_summary_fields(data: dict[str, Any], default_app_id: int) -> dict[str, str]:
    """Extract normalized summary metadata from a HAP Store success JSON response."""
    sources: list[dict[str, Any]] = [data]
    nested = data.get("data")
    if isinstance(nested, dict):
        sources.append(nested)

    app_id = _first_present(sources, ("id", "app_id", "submission_id"))
    version = _first_present(sources, ("version_name", "version", "app_version"))
    version_code = _first_present(sources, ("version_code",))
    if version is not None and version_code is not None and str(version_code) not in str(version):
        version_display = f"{version} ({version_code})"
    elif version is not None:
        version_display = str(version)
    elif version_code is not None:
        version_display = str(version_code)
    else:
        version_display = "未知"

    raw_status = _first_present(sources, ("submission_status", "audit_status"))
    raw_edit_url = _first_present(sources, ("edit_url", "manage_url", "url"))
    if isinstance(raw_edit_url, str) and raw_edit_url.strip():
        edit_url = raw_edit_url.strip()
        if edit_url.startswith("/"):
            edit_url = f"https://{HOST}{edit_url}"
    else:
        edit_url = "未知"

    return {
        "app_id": str(app_id) if app_id is not None else str(default_app_id),
        "version": version_display,
        "review_status": format_review_status(raw_status),
        "edit_url": edit_url,
    }


def _md_cell(value: str) -> str:
    return value.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").replace("|", "\\|")


def emit_summary(
    *,
    tag: str,
    app_id: int,
    package_name: str,
    package_size: int,
    result: dict[str, Any],
    api_key: str | None = None,
) -> None:
    """Write sanitized publish summary to stdout and $GITHUB_STEP_SUMMARY if set."""
    fields = extract_summary_fields(result, app_id)
    tag_display = sanitize_text(tag.strip() or "（未指定）", api_key)
    app_id_display = sanitize_text(fields["app_id"], api_key)
    package_display = sanitize_text(f"{package_name}（{format_file_size(package_size)}）", api_key)
    version_display = sanitize_text(fields["version"], api_key)
    status_display = sanitize_text(fields["review_status"], api_key)
    edit_url_display = sanitize_text(fields["edit_url"], api_key)

    lines = [
        "HAP Store 更新提交成功：",
        f"- Release Tag: {tag_display}",
        f"- 应用 ID: {app_id_display}",
        f"- 安装包: {package_display}",
        f"- 返回版本: {version_display}",
        f"- 审核状态: {status_display}",
        f"- 编辑地址: {edit_url_display}",
    ]
    print("\n".join(lines))

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY", "").strip()
    if summary_path:
        markdown = (
            "### HAP Store 同步结果\n\n"
            "| 项目 | 值 |\n"
            "| --- | --- |\n"
            f"| Release Tag | {_md_cell(tag_display)} |\n"
            f"| 应用 ID | {_md_cell(app_id_display)} |\n"
            f"| 安装包 | {_md_cell(package_display)} |\n"
            f"| 返回版本 | {_md_cell(version_display)} |\n"
            f"| 审核状态 | {_md_cell(status_display)} |\n"
            f"| 编辑地址 | {_md_cell(edit_url_display)} |\n\n"
        )
        with Path(summary_path).open("a", encoding="utf-8", newline="\n") as summary_file:
            summary_file.write(markdown)


def argument_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=f"向 HAP Store 同步发布版本更新（开放 API：{KEY_PAGE}）"
    )
    parser.add_argument("--id", required=True, help="HAP Store 我的投稿中的应用 ID（正整数）")
    parser.add_argument("--package", type=Path, required=True, help=".hap / .app / .hsp 安装包路径")
    parser.add_argument("--notes-file", type=Path, help="UTF-8 Markdown 更新说明文件（可选）")
    parser.add_argument("--tag", default="", help="GitHub Release Tag（用于日志与汇总展示）")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = argument_parser().parse_args(argv)
    api_key: str | None = None
    try:
        app_id = parse_app_id(args.id)
        _, package_size = validate_package(args.package)
        update_notes = read_notes_file(args.notes_file)
        api_key = read_api_key()
        verify_api_key(api_key)
        result = upload_update(api_key, app_id, args.package, update_notes)
        emit_summary(
            tag=args.tag,
            app_id=app_id,
            package_name=args.package.name,
            package_size=package_size,
            result=result,
            api_key=api_key,
        )
        return 0
    except (ValueError, OSError, http.client.HTTPException) as error:
        print(f"操作失败：{sanitize_text(str(error), api_key)}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())

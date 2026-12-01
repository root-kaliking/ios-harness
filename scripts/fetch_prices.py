#!/usr/bin/env python3
"""ISH 模型价格目录抓取脚本。

每日由 GitHub Actions 定时运行：从公开数据源拉取各厂商模型定价，
归一化为「美元 / 百万 token」，生成 data/model_prices.json 提交回仓库。
App 启动/定时从该 raw 文件拉取更新本地价目表。

数据源优先级：
  1. OpenRouter 公开 API（免费、无需密钥、覆盖全主流厂商）
  2. LiteLLM model_prices_and_context_window.json（备用）

零第三方依赖，仅用标准库，便于在任意 CI runner 直接运行。
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone

SCHEMA_VERSION = 1
OPENROUTER_URL = "https://openrouter.ai/api/v1/models"
LITELLM_URL = (
    "https://raw.githubusercontent.com/BerriAI/litellm/main/"
    "model_prices_and_context_window.json"
)
TIMEOUT = 30
RETRIES = 3
TOKEN_PER_MILLION = 1_000_000.0

HEADERS = {
    "User-Agent": "ish-price-fetcher/1.0",
    "Accept": "application/json",
}


def fetch_json(url: str) -> dict:
    """带重试的 GET + JSON 解析。"""
    last_error: Exception | None = None
    for attempt in range(1, RETRIES + 1):
        try:
            req = urllib.request.Request(url, headers=HEADERS)
            with urllib.request.urlopen(req, timeout=TIMEOUT) as resp:
                return json.loads(resp.read().decode("utf-8"))
        except (urllib.error.URLError, OSError, ValueError) as exc:
            last_error = exc
            print(f"  抓取失败 {url} (第 {attempt}/{RETRIES} 次): {exc}", file=sys.stderr)
            if attempt < RETRIES:
                time.sleep(2 * attempt)
    raise RuntimeError(f"无法抓取 {url}: {last_error}")


def to_float(value) -> float | None:
    """把 OpenRouter / LiteLLM 的价格字段安全转成非负浮点数。"""
    if value is None or value == "":
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    if not math.isfinite(number) or number < 0:
        return None
    return number


def from_openrouter(payload: dict) -> list[dict]:
    """OpenRouter: 每 token 美元价 → 每百万 token 美元价。"""
    entries: list[dict] = []
    for model in payload.get("data", []):
        model_id = str(model.get("id", ""))
        if not model_id:
            continue
        # 跳过 :free 变体，避免其 0 价覆盖同名的正价模型
        if ":free" in model_id.lower():
            continue
        pricing = model.get("pricing") or {}
        prompt = to_float(pricing.get("prompt"))
        completion = to_float(pricing.get("completion"))
        if prompt is None or completion is None:
            continue
        # 裸模型名（去掉 vendor/ 前缀），匹配用户在 ModelPreset 填的 modelName
        bare = model_id.split("/")[-1]
        if not bare:
            continue
        provider = model_id.split("/")[0] if "/" in model_id else ""
        entries.append({
            "modelPattern": bare,
            "inputPerMillion": round(prompt * TOKEN_PER_MILLION, 6),
            "outputPerMillion": round(completion * TOKEN_PER_MILLION, 6),
            "provider": provider,
            "contextWindow": model.get("context_length") or None,
        })
    return entries


def from_litellm(payload: dict) -> list[dict]:
    """LiteLLM 备用源：input/output_cost_per_token 同样是每 token 美元。"""
    entries: list[dict] = []
    for name, model in payload.items():
        if not isinstance(model, dict):
            continue
        prompt = to_float(model.get("input_cost_per_token"))
        completion = to_float(model.get("output_cost_per_token"))
        if prompt is None or completion is None:
            continue
        bare = name.split("/")[-1]
        provider = name.split("/")[0] if "/" in name else ""
        entries.append({
            "modelPattern": bare,
            "inputPerMillion": round(prompt * TOKEN_PER_MILLION, 6),
            "outputPerMillion": round(completion * TOKEN_PER_MILLION, 6),
            "provider": provider,
            "contextWindow": model.get("max_input_tokens") or None,
        })
    return entries


def dedupe(entries: list[dict]) -> list[dict]:
    """按 modelPattern 去重；同名保留单价最高者，避免免费变体覆盖正价。"""
    best: dict[str, dict] = {}
    for entry in entries:
        pattern = entry["modelPattern"]
        existing = best.get(pattern)
        if existing is None:
            best[pattern] = entry
            continue
        existing_score = existing["inputPerMillion"] + existing["outputPerMillion"]
        new_score = entry["inputPerMillion"] + entry["outputPerMillion"]
        if new_score > existing_score:
            best[pattern] = entry
    return sorted(best.values(), key=lambda e: e["modelPattern"].lower())


def build_catalog() -> dict:
    source_label = "OpenRouter /api/v1/models"
    source_url = OPENROUTER_URL
    try:
        print("数据源: OpenRouter API ...", file=sys.stderr)
        entries = from_openrouter(fetch_json(OPENROUTER_URL))
        if not entries:
            raise RuntimeError("OpenRouter 返回空规则集")
    except Exception as exc:  # noqa: BLE001 - 备用源兜底
        print(f"OpenRouter 不可用，切换 LiteLLM: {exc}", file=sys.stderr)
        source_label = "LiteLLM model_prices_and_context_window.json"
        source_url = LITELLM_URL
        entries = from_litellm(fetch_json(LITELLM_URL))
        if not entries:
            raise RuntimeError("所有数据源均未返回有效规则，中止更新")

    rules = dedupe(entries)
    return {
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "source": source_label,
        "sourceURL": source_url,
        "currency": "USD",
        "unit": "USD per 1M tokens",
        "modelCount": len(rules),
        "rules": rules,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="抓取模型价格生成 ISH 价目表")
    parser.add_argument(
        "--output",
        default=os.path.join("data", "model_prices.json"),
        help="输出路径（默认 data/model_prices.json）",
    )
    args = parser.parse_args()

    catalog = build_catalog()
    output = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(output), exist_ok=True)

    # 仅在内容实质变化时写文件，避免每天产生无意义提交
    if os.path.exists(output):
        try:
            with open(output, "r", encoding="utf-8") as fh:
                previous = json.load(fh)
            previous_rules = previous.get("rules")
            if previous_rules == catalog["rules"]:
                print("价格无变化，跳过写入。", file=sys.stderr)
                return 0
        except (OSError, ValueError):
            pass

    with open(output, "w", encoding="utf-8") as fh:
        json.dump(catalog, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    print(f"已写入 {output}：{catalog['modelCount']} 个模型，来源 {catalog['source']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

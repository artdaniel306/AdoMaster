"""
在指定 Work Item 加上 / 拿掉 tag（System.Tags；不分大小寫，已有 / 本來就沒有的 tag 略過）。

用法:
  python update_tags.py --id 12345 --add env:Test_SaaS
  python update_tags.py --id 12345 --add env:Prod_SaaS --remove env:Prod_Local --out D:\\result.json

輸出（有指定 --out 時）:
  { id, tags: [...更新後的所有 tag], added: [...], removed: [...] }

進度訊息輸出在 stdout，錯誤訊息輸出在 stderr（exit code 1）。
設定沿用 data/.env，只使用 Python 標準函式庫。需要 PAT 的 Work Items (Read & Write) 權限。
"""

import argparse
import os

from ado.cli import run
from ado.config import get_config
from ado.errors import AdoError
from ado.output import write_json
from ado.work_items import split_tags, update_tags


def main():
    parser = argparse.ArgumentParser(description="在 Work Item 加上 / 拿掉 tag")
    parser.add_argument("--id", required=True, type=int, help="Work Item id")
    parser.add_argument("--add", action="append", default=[], help="要加上的 tag（可重複指定）")
    parser.add_argument("--remove", action="append", default=[], help="要拿掉的 tag（可重複指定）")
    parser.add_argument("--out", help="把結果輸出成 JSON")
    args = parser.parse_args()

    for t in args.add + args.remove:
        if not t.strip() or ";" in t:
            raise AdoError(f"[錯誤] tag 不可為空白或包含分號：{t!r}")

    cfg = get_config()
    print(f"更新 #{args.id} 的 tag…", flush=True)
    item, added, removed = update_tags(cfg, args.id, [t.strip() for t in args.add], [t.strip() for t in args.remove])
    tags = split_tags(item.get("fields", {}).get("System.Tags"))
    changes = [f"+{t}" for t in added] + [f"-{t}" for t in removed]
    print(f"完成，#{args.id}：{'、'.join(changes) or '不需變更'}", flush=True)
    if args.out:
        write_json(os.path.abspath(args.out), {"id": args.id, "tags": tags, "added": added, "removed": removed})


if __name__ == "__main__":
    run(main)

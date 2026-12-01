for f in *.md; do
  [ "$f" = "README.md" ] && continue

  # Check if line 3 is also the Archived banner before stripping lines 1-2
  if [ "$(sed -n '3p' "$f")" = "> **Archived:** This document is outdated and kept for historical reference only. See [Current Setup Guide](../README.md) instead." ]; then
    tail -n +3 "$f" > "${f}.tmp" && mv "${f}.tmp" "$f"
  fi
done
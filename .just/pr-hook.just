# .just/pr-hook.just

# called from pr recipe in .just/gh-process.just

# run this before creating a PR - no PR if this errors out
_pr-hook:
    just shellcheck
    just editorconfig_check
    just claude_permissions_sort
    # template-repo only: keep CHECKSUMS.json at what main will regenerate
    # (#202); clean_template removes the preview script in derived repos
    @if [ -f .just/lib/checksums_preview.sh ]; then just _checksums_autoregen; fi
    @echo "{{BLUE}}Feel free to add more to the _pr-hook...{{NORMAL}}"

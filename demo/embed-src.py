#!/usr/bin/env python3
"""Embed verbatim scaffold source into the showcase page.

Reads every hook / skill / contract file this page describes, HTML-escapes it,
and injects an expandable "View source" panel into the matching card. Idempotent:
each generated panel is marked data-gen="1" and stripped before re-injection, so
re-running after a source change refreshes the embedded text in place.

    python3 demo/embed-src.py        # rewrites demo/scaffold-showcase.html

Self-contained output: the panels carry the text, so the published page needs no
access to the repo. Skills embed their SKILL.md only (not the references/ dirs).
"""
import html
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
PAGE = os.path.join(HERE, "scaffold-showcase.html")
# Publish variant: body-only (style + body markup) for the Artifact host, which
# supplies its own <!doctype>/<head>/<body>. Kept in sync — regenerated here.
ARTIFACT = os.path.join(HERE, "scaffold-showcase.artifact.html")

# Visible card name  ->  repo-relative source file. Keys must match the page's
# hook <span class="id"> and card <h3> text exactly.
MANIFEST = {
    # hooks
    "session-start":     ".agents/hooks/policy/session-start.sh",
    "guard-destructive": ".agents/hooks/lib/guard-destructive.py",
    "wait-gate":         ".agents/hooks/lib/wait-gate.py",
    "post-edit-check":   ".agents/hooks/policy/post-edit-check.sh",
    "sources-capture":   ".agents/hooks/policy/sources-capture.sh",
    "stop-investigate":  ".agents/hooks/policy/stop-investigate.sh",
    "session-wrap":      ".agents/hooks/policy/session-wrap.sh",
    "pre-compact":       ".agents/hooks/policy/pre-compact.sh",
    "protected-warn":    ".agents/hooks/policy/protected-warn.sh",
    "qa-fingerprint":    ".agents/hooks/policy/qa-fingerprint.sh",
    "guard-publish":     ".agents/hooks/lib/guard-publish.py",
    "workflow-guard":    ".agents/hooks/lib/workflow_guard.py",
    "denied-tool":       ".agents/hooks/policy/denied-tool.sh",
    "keychain-notice":   ".agents/hooks/policy/keychain-notice.sh",
    "edit-record":       ".agents/hooks/policy/edit-record.sh",
    "ui-gate":           ".agents/hooks/policy/ui-gate.sh",
    "genome-inject":     ".agents/hooks/policy/genome-inject.sh",
    "provenance-gate":   ".agents/hooks/policy/provenance-gate.sh",
    "teardown-gate":     ".agents/hooks/policy/teardown-gate.sh",
    "worktree-provision": ".agents/hooks/policy/worktree-provision.sh",
    "worktree-sessions": ".agents/hooks/policy/worktree-sessions.sh",
    "parallel-writers-gate": ".agents/hooks/policy/parallel-writers-gate.sh",
    "workloop-authority": ".agents/hooks/policy/workloop-authority.sh",
    "product-folder":    ".agents/hooks/lib/product_folder.py",
    "workloop-inbox":    ".agents/hooks/lib/workloop-inbox.py",
    "agent-waits":       ".agents/hooks/lib/agent_waits.py",
    "iterm-attention":   ".agents/hooks/lib/iterm_attention.py",
    "task-readouts":     ".agents/hooks/lib/task_readouts.py",
    "agent-rates":       ".agents/hooks/lib/agent_rates.py",
    "style-inject":      ".agents/hooks/policy/style-inject.sh",
    "session-end":       ".agents/hooks/policy/session-end.sh",
    "proxy-file-guard":  ".agents/hooks/policy/proxy-file-guard.sh",
    "audit-keys-guard":  ".agents/hooks/policy/audit-keys-guard.sh",
    "heldout-data-guard": ".agents/hooks/policy/heldout-data-guard.sh",
    "untrusted-content": ".agents/hooks/policy/untrusted-content.sh",
    "command-time":      ".agents/hooks/lib/command_time.py",
    "stall-watch":       ".agents/hooks/lib/stall_watch.py",
    # skills (SKILL.md only)
    "workflow-answer":                    ".agents/skills/workflow-answer/SKILL.md",
    "workflow-ship":                      ".agents/skills/workflow-ship/SKILL.md",
    "workflow-operate":                   ".agents/skills/workflow-operate/SKILL.md",
    "workflow-build":                     ".agents/skills/workflow-build/SKILL.md",
    "implement-and-test":                 ".agents/skills/implement-and-test/SKILL.md",
    "workflow-fix":                       ".agents/skills/workflow-fix/SKILL.md",
    "workflow-write":                     ".agents/skills/workflow-write/SKILL.md",
    "workflow-research":                  ".agents/skills/workflow-research/SKILL.md",
    "workflow-spec":                      ".agents/skills/workflow-spec/SKILL.md",
    "workflow-scaffold":                  ".agents/skills/workflow-scaffold/SKILL.md",
    "workflow-verify":                    ".agents/skills/workflow-verify/SKILL.md",
    "workflow-merge":                     ".agents/skills/workflow-merge/SKILL.md",
    "scalability-audit":                  ".agents/skills/scalability-audit/SKILL.md",
    "search-and-cite":                    ".agents/skills/search-and-cite/SKILL.md",
    "research-claims":                    ".agents/skills/research-claims/SKILL.md",
    "security-audit":                     ".agents/skills/security-audit/SKILL.md",
    "thermo-nuclear-code-quality-review": ".agents/skills/thermo-nuclear-code-quality-review/SKILL.md",
    "release-hardening":                  ".agents/skills/release-hardening/SKILL.md",
    "seo-geo-growth-audit":               ".agents/skills/seo-geo-growth-audit/SKILL.md",
    "app-store-audit":                    ".agents/skills/app-store-audit/SKILL.md",
    "acquisition-audit":                  ".agents/skills/acquisition-audit/SKILL.md",
    "frontend-design":                    ".agents/skills/frontend-design/SKILL.md",
    "workloop":                           ".agents/skills/workloop/SKILL.md",
    "panspermia-mutation":                ".agents/skills/panspermia-mutation/SKILL.md",
    "qa-verifier":                        ".agents/skills/qa-verifier/SKILL.md",
    "pentesting":                         ".agents/skills/pentesting/SKILL.md",
    "security-scan":                      ".agents/skills/security-scan/SKILL.md",
    "dynamic-security-scan":              ".agents/skills/dynamic-security-scan/SKILL.md",
    "perf-budget":                        ".agents/skills/perf-budget/SKILL.md",
    "test-harness":                       ".agents/skills/test-harness/SKILL.md",
    "page-load-audit":                    ".agents/skills/page-load-audit/SKILL.md",
    "diagnosing-bugs":                    ".agents/skills/diagnosing-bugs/SKILL.md",    "market-researcher":                  ".agents/skills/market-researcher/SKILL.md",
    "grilling":                           ".agents/skills/grilling/SKILL.md",
    "grill-me":                           ".agents/skills/grill-me/SKILL.md",
    "domain-modeling":                    ".agents/skills/domain-modeling/SKILL.md",
    "mobile-responsive-web":              ".agents/skills/mobile-responsive-web/SKILL.md",
    "react-native-expert":                ".agents/skills/react-native-expert/SKILL.md",
    "check-layout.py":                    ".agents/check-layout.py",
    "mcp.py":                             ".agents/mcp.py",
    # contract / tracking / config
    "AGENTS.md":       "AGENTS.md",
    "frontend.md":     ".agents/rules/frontend.md",
    "stack-nextjs.md": ".agents/rules/stack-nextjs.md",
    "breadcrumbs.md":  ".agents/breadcrumbs.md.example",
    "debt-log.md":     ".agents/debt-log.md",
    "config.json":     ".agents/config.json.example",
    "decisions.md":    ".agents/decisions.md.example",
    "knowledge/":      ".agents/knowledge/README.md",
    "export-scaffold.py": ".agents/export-scaffold.py",
    "merge-kit.py":    ".agents/export/merge-kit.py",
    # mechanisms
    "workloop.py":     ".agents/workloop.py",
    "access.py":       ".agents/access.py",
    "revert-check.sh": ".agents/revert-check.sh",
    "check-all.sh":    ".agents/check-all.sh",
    "owed.py":         ".agents/hooks/lib/owed.py",
    "statusline.py":   ".agents/claude/statusline.py",
    "readout.py":      ".agents/hooks/lib/readout.py",
    "review-harness":  ".agents/eval/review-harness/README.md",
    "delegation.md":   ".agents/claude/delegation.md",
    "plan-research.md": ".agents/playbooks/plan-research.md",
    # contracts
    "researcher.md":            ".agents/personas/researcher.md",
    "implementer.md":           ".agents/personas/implementer.md",
    "reviewer.md":              ".agents/personas/reviewer.md",
    "qa-verifier.md":           ".agents/personas/qa-verifier.md",
    "mechanic.md":              ".agents/personas/mechanic.md",
    "explorer.md":              ".agents/personas/explorer.md",
    "learning-reporter.md":     ".agents/personas/learning-reporter.md",
    "diff-wrap.md":             ".agents/playbooks/diff-wrap.md",
    "report-implementation.md": ".agents/playbooks/report-implementation.md",
    "report-investigation.md":  ".agents/playbooks/report-investigation.md",
    "hostile-review.md":        ".agents/playbooks/hostile-review.md",
    "learning-report.md":       ".agents/playbooks/learning-report.md",
    "review-axes.md":           ".agents/playbooks/review-axes.md",
    "breadcrumb-burndown.md":   ".agents/playbooks/breadcrumb-burndown.md",
}

ARTICLE = re.compile(r'(<article class="(?:hook|card)"[^>]*>)(.*?)(</article>)', re.S)
HOOK_ID = re.compile(r'<span class="id">(.*?)</span>')
CARD_H3 = re.compile(r'<h3>(.*?)</h3>')
OLD_GEN = re.compile(r'\s*<details class="src" data-gen="1">.*?</details>', re.S)


def panel(rel):
    path = os.path.join(REPO, rel)
    with open(path, encoding="utf-8") as f:
        text = f.read()
    n = text.count("\n") + (0 if text.endswith("\n") else 1)
    body = html.escape(text)
    # A Markdown source holds each paragraph on one line, so its panel wraps; code keeps its lines.
    kind = ' class="prose"' if rel.endswith((".md", ".md.example")) else ""
    return (
        '<details class="src" data-gen="1">'
        f'<summary>View source <span class="lines">· {n} lines</span></summary>'
        f'<div class="srcpath">{html.escape(rel)}</div>'
        f'<pre{kind}><code>{body}</code></pre>'
        '</details>'
    )


def repl(m):
    open_tag, inner, close = m.group(1), m.group(2), m.group(3)
    inner = OLD_GEN.sub("", inner)                       # idempotent refresh
    name_m = HOOK_ID.search(inner) or CARD_H3.search(inner)
    if not name_m:
        return m.group(0)
    name = name_m.group(1).strip()
    rel = MANIFEST.get(name)
    if not rel:
        return open_tag + inner + close
    inner = inner.rstrip()
    return f"{open_tag}{inner}\n              {panel(rel)}\n            {close}"


class PageError(Exception):
    """The page cannot be rebuilt: it lacks a block the publish variant is cut from."""


def render(page):
    """The page with every panel rebuilt from its source, and the publish variant built from it.

    `check-inventory.py` compares both with the files on disk.
    """
    out = ARTICLE.sub(repl, page)
    style = re.search(r"<style>.*?</style>", out, re.S)
    body = re.search(r"<body>(.*)</body>", out, re.S)
    if style is None or body is None:
        raise PageError(f"{os.path.relpath(PAGE, REPO)} has no <style> or <body> block to build the publish variant from")
    return out, style.group(0) + "\n\n" + body.group(1).strip() + "\n"


def main():
    with open(PAGE, encoding="utf-8") as f:
        page = f.read()
    seen = set(HOOK_ID.findall(page)) | set(CARD_H3.findall(page))
    missing = [k for k in MANIFEST if k not in seen]
    if missing:
        sys.stderr.write("warning: manifest keys not found on page: %s\n" % ", ".join(missing))
    try:
        out, artifact = render(page)
    except PageError as error:
        sys.exit(f"embed-src: {error}")
    with open(PAGE, "w", encoding="utf-8") as f:
        f.write(out)
    embedded = out.count('data-gen="1"')
    print(f"embedded {embedded} source panels across {len(ARTICLE.findall(out))} cards -> {os.path.relpath(PAGE, REPO)}")
    with open(ARTIFACT, "w", encoding="utf-8") as f:
        f.write(artifact)
    print(f"wrote publish variant -> {os.path.relpath(ARTIFACT, REPO)}")


if __name__ == "__main__":
    main()

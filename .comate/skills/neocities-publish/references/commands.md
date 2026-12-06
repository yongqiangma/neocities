# 发布命令参考

推荐从工程根运行 wrapper：
`ruby .comate/skills/neocities-publish/scripts/publish.rb ...`。
也可直接 `bundle exec ruby bin/work ... --host http://127.0.0.1:9292`。
依赖需要先按 `LOCAL-DEMO.md` 构建 Docker 镜像或安装 Gemfile 中的 gem。

## 命令

- `article PATH.md --slug NAME`：渲染并发布，首次未指定权限默认为私密。
- `article PATH.md`：通过当前目标网站下的本地记录匹配名称；首次必须有名称。
- `render PATH.md --output NEW_DIR`：只生成 HTML、CSS 和引用资源，不发布。
- `publish NAME CLEAN_DIR`：保留原目录发布命令，目录须有 index.html；
  原来的首次公开默认行为保留，skill 发布敏感目录应明确指定 private。
- `settings NAME`：只更新标题、简介、标签、权限，不创建版本。
- `list --json`：返回所属账号作品状态。
- `unpublish NAME`：撤回发布。

设置开关：
`--title`、`--description`、`--tags`（逗号分隔）、`--visibility`、
`--note`（本次版本说明）。
`article`、`publish`、`settings` 支持 `--dry-run`，只在本地检查；
`render --dry-run` 不写输出目录。其他命令会拒绝 dry-run，避免意外发起请求。
`--project-dir` 设置发布记录所在目录；不保存凭据。

## Front matter

```markdown
---
title: 我的文章
description: 一句话介绍这篇文章
tags: [文章, 示例]
author: 示例作者
date: 2026-12-04
slug: my-article
visibility: private
---
# 我的文章

这是正文。
![图片](images/cover.png)
[附件](files/notes.pdf)
```

标题优先取 `--title`，其次 front matter，再其次第一个 H1。
简介可显式设置，否则从正文推断。
front matter 只允许 title、description、tags、author、date、slug、visibility。
文章可以包含 GFM 表格和 fenced code block；原始 HTML 被净化，不执行脚本。

本地图片／附件必须位于 Markdown 文件所在目录或其子目录，拒绝上级路径、
隐藏文件、密钥和符号链接；资源会重命名到输出包的 assets 中。
外部 http(s) 图片和链接保留，不在构建时下载。

## 认证与目标

采用本站的 WORK_API_KEY 或 WORK_USER／WORK_PASS，不使用公司认证。
本地 wrapper 默认 127.0.0.1:9292；直接 bin/work 保留原来的 4567 默认值。
其他目标由用户明确指定且必须 HTTPS；POPO 地址会被拒绝。

## 本地发布记录

`.neocities.json` 包含目标网站、源文件、作品名称、账号标识和已发布版本。
更新时匹配网站与源文件，复用作品名称，保留服务器的可见范围。
记录不保存密码、认证头、密钥或权限。
版本不匹配时先停止；没有可信记录时不要声称一定是更新。

# Markdown 文章发布

本工程支持把 Markdown 转为独立 HTML 文章，再通过自己的作品服务发布。
不使用 POPO、公司认证或第三方文章托管。

## 准备环境

先按 [LOCAL-DEMO.md](LOCAL-DEMO.md) 启动 Docker 服务。已有环境更新后需要安装
新增的 `kramdown` 和 `kramdown-parser-gfm` 依赖，推荐：

```sh
docker compose -f compose.local.yml up -d --build
```

也可以在已有 web 容器里 `bundle install` 后重启 web。文章命令不依赖应用启动
来做本地渲染，但需要这些 gem；目录发布仍使用 Ruby 标准库。

## 文章格式

```markdown
---
title: 我的第一篇文章
description: 一篇介绍作品发布的文章
tags: [文章, 示例]
author: 示例作者
date: 2026-12-04
slug: first-article
visibility: private
---
# 我的第一篇文章

正文支持标题、列表、引用、表格和代码块。
![图片](images/cover.png)
[附件](files/notes.pdf)
```

可选 front matter 字段：`title`、`description`、`tags`、`author`、`date`、
`slug`、`visibility`。不接受任意其他 YAML 字段或对象。

- 标题优先用 CLI `--title`，其次 front matter，再其次第一个 H1／文件名。
- 简介未提供时从正文推断；标签最多 8 个，每个最多 24 字符。
- Markdown 输入限 UTF-8、2 MB；发布包总量限 100 MB。
- GFM 表格、代码围栏和常见 Markdown 可用，代码以等宽字体显示，没有运行代码功能。
- 原始 HTML 被净化，不保留脚本、事件属性和 `javascript:` 链接。
- 仅打包文内引用的本地图片／附件，不上传 Markdown 原文及整个工程。
- 相对资源须在文章目录或其子目录；不接受 `..`、隐藏文件、密钥或符号链接。
- 外部图片和链接保留原地址，不在构建时下载；外部资源能否显示取决于其访问条件。
- 图片／附件重命名到输出包的 `assets/`，页面会同步改写引用。

## CLI：先检查，再发布

在工程根目录执行（下例为公开的本机演示账号，不要用于生产）：

```sh
docker compose -f compose.local.yml exec -T web bundle exec ruby bin/work article \
  .comate/skills/neocities-publish/evals/fixtures/article.md \
  --host http://127.0.0.1:9292 --slug demo-article \
  --visibility internal --tags '文章, 示例' --dry-run
```

`--dry-run` 不连接发布服务、不写输出目录、不写发布记录，仅输出计划。
确认文件与权限无误后，提供本站认证并去掉 `--dry-run`：

```sh
docker compose -f compose.local.yml exec -T \
  -e WORK_HOST=http://127.0.0.1:9292 -e WORK_USER=localdemo \
  -e 'WORK_PASS=LocalDemo2026!' \
  web bundle exec ruby bin/work article \
  .comate/skills/neocities-publish/evals/fixtures/article.md \
  --slug demo-article --visibility internal --note '首次发布'
```

返回链接形如 `http://127.0.0.1:9292/w/demo-article/`。`internal` 为本站有效
登录用户可见，不代表已接入企业 SSO。生产自动化推荐用 `WORK_API_KEY` 环境变量。
密码或密钥不会写入本地发布记录；不要将真实值加入脚本或提交。

### 更新文章

成功后工程根目录生成 Git 忽略的 `.neocities.json`，记录目标网站、源文件、
名称、作者账号、版本及内容摘要。再次发布同一文件可省略名称：

```sh
docker compose -f compose.local.yml exec -T \
  -e WORK_HOST=http://127.0.0.1:9292 -e WORK_USER=localdemo \
  -e 'WORK_PASS=LocalDemo2026!' \
  web bundle exec ruby bin/work article articles/my-article.md --note '更新正文'
```

示例路径请替换成首次发布的同一文件。未指定 `--visibility` 时保留服务器当前权限，
不会重放文件内旧的 `visibility`。版本与本地记录不一致时会停止，不自动覆盖或重发。
记录丢失时应明确指定 `--slug` 并核对目标作品；不把另一站点记录当作当前站点记录。
本机宿主与 Docker 中的绝对路径不同，请保持同一种发布方式以便源文件匹配。
发布时还会在服务器核对实际文件内容摘要，草稿被另一次上传改动时拒绝发布，
避免只核对版本号却发布错误内容。

新文章默认私密；front matter 的 visibility 只作为首次创建的设置。
只做本地渲染、dry-run 和失败发布不更新记录。

### 只渲染，不发布

输出目录必须不存在，且父目录存在；不会覆盖已有文件：

```sh
docker compose -f compose.local.yml exec -T web bundle exec ruby bin/work render \
  .comate/skills/neocities-publish/evals/fixtures/article.md --output article-preview
```

生成 `article-preview/index.html`、样式和引用资源，可本地预览。

### 目录发布和元信息

原命令仍可用：

```sh
ruby bin/work publish my-site path/to/clean-site --host http://127.0.0.1:9292 \
  --title '我的网站' --description '简介' --tags '网站, 示例' \
  --visibility private --note '更新页面'
```

目录必须有 `index.html`，混入 `.env`、隐藏文件、密钥、存储数据或明显凭据时拒绝，
应另建干净发布目录，不自动删除原文件。此次 CLI 发布版本只包含清单中的文件，
不带入草稿中已经不再引用的旧附件；旧附件可能仍保留在草稿中。
旧目录命令未明确设置首次权限时仍保持原来的公开默认行为。

只改元信息、不创建版本：

```sh
ruby bin/work settings my-site --host http://127.0.0.1:9292 \
  --description '新简介' --tags '网站, CLI' --visibility private
```

可选通用开关：`--json`、`--project-dir DIR`（发布记录所在目录）、
`--no-state`（显式不读写记录，不能当作绕过冲突的默认方式）。

## Comate 项目 skill

本工程提供 `.comate/skills/neocities-publish/SKILL.md`。以这个工程为工作区
重新加载技能或开启新会话后，可说：

> 把 articles/my-article.md 发布到我的 neocities 网站，名称 my-article，仅登录用户可见。

> 更新上次的文章，保持链接和权限不变，先给我看发布计划。

> 只把这篇 Markdown 生成 HTML，不要发布。

skill 的轻量入口：

```sh
ruby .comate/skills/neocities-publish/scripts/publish.rb article articles/my-article.md \
  --slug my-article --visibility private --dry-run
```

宿主 Ruby 无文章依赖时，在 Docker 中运行同一路径。入口默认本机 `9292`，
直接 `bin/work` 保留原来的 `4567` 默认值；请使用 WORK_HOST 或 --host 明确目标。

## 验证

```sh
docker compose -f compose.local.yml exec -T web bundle exec ruby tests/article_cli_tests.rb
docker compose -f compose.local.yml exec -T web bundle exec ruby -e \
  'require "./tests/works_tests"; require "./tests/article_api_tests"; require "./tests/work_publication_tests"; require "./tests/site_file_tests"; require "./tests/site_tests"'
docker compose -f compose.local.yml exec -T web bundle exec ruby local-demo/verify-article.rb
```

API 回归会重建独立测试库，勿使用实际业务数据库。最后一项只测试
`127.0.0.1:9292`，创建测试文章，验证 Markdown、资源、记录、更新及权限后撤回发布。
项目 skill 的三组用例在其 `evals/` 中，评估输出在被 Git 忽略的 sibling workspace 中。

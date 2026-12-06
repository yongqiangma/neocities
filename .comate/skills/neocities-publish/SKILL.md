---
name: neocities-publish
description: 将 Markdown 文章或独立 HTML 网站发布到本工程的 neocities 网站。用户要求“发布文章到 neocities”“把 Markdown 发到我的网站”“更新上次的文章”“用 CLI 发布网页”“设为仅登录用户可见”时使用，即使未明确说 skill。支持文章排版、本地图片附件打包、标题简介标签、权限确认和保留链接更新。不要用于发布到 POPO、知识库、GitHub Pages，或部署本工程的 Ruby 后端。
---

# Neocities 文章与作品发布

通过本工程真实的 `bin/work` 发布，不调用官方 POPO 脚本，不复制公司登录凭据。
新文章默认仅作者可见；更新已发布文章时，未明确要求改变的可见范围保持原样。

## 先确定用户目标

- 用户明确要求发布到 **neocities、本工程、自建作品网站** 时使用此技能。
- 用户要求 POPO、知识库或其他平台时停止本技能，交回该平台专用能力。
- 用户只要排版、预览或生成文章，没有要求上线时，只运行 `render`。
- 本工程是 Ruby 后端应用，不能把工程根目录当成网页目录上传。
- 不自动提交或推送 Git，不发送反馈、不安装其他技能、不修改官方技能。

## 使用实际发布入口

技能目录中的 `scripts/publish.rb` 是轻量入口，会找到所属工程的 CLI。
从工程根目录运行；输入文件路径保持用户指定。先读取 `bin/work --help` 或
`references/commands.md`，不编造现有命令没有支持的开关。

本地默认站点是 `http://127.0.0.1:9292`。其他站点只使用用户明确指定的
`WORK_HOST` 或 `--host`，先确认是 neocities 服务；非本机地址须 HTTPS。
工具会拒绝 POPO 发布地址，不能为绕过拒绝改脚本或尝试另一个平台。

认证通过 `WORK_API_KEY`，或 `WORK_USER` / `WORK_PASS` 环境变量提供。
不要读取、输出或复制 `config.yml`、公司登录缓存、浏览器 Cookie。
没有有效认证时，先完成无需认证的本地检查，再让用户配置本站账号。
只在 `LOCAL-DEMO.md` 明确说明的本机开发站点上使用公开的演示账号。

## 一次发布的流程

1. **读取内容**：检查 Markdown、front matter、将发布的 HTML 和引用文件。
   明确判断有无敏感信息。工具会拦截密钥文件和明显凭据，但不能替代对
   员工信息、业务指标等内容的判断。
2. **确定输入**：
   - Markdown：用 `article`；自动转为 HTML，只打包文内引用的本地图片／附件。
   - 已构建网站：用 `publish <名称> <干净目录>`，其中必须有 `index.html`。
   - 不自动遍历工程、下载外部图片或补全链接中的私有文件。
   - 本地资源限文章所在目录以内，不跟随符号链接、`..` 或隐藏文件。
3. **检查本地记录**：只读工程根 `.neocities.json`。记录按目标网站和源文件匹配，
   自动复用原作品名称。多个匹配时请用户选，不把其他网站的记录用于本站。
   不把记录中的旧权限当作当前权限。
4. **先检查计划**：对 `article`、`publish`、`settings` 运行相同命令并带 `--dry-run`。它不请求网络、不写输出目录、
   不写发布记录。检查目标、名称、文件清单和权限，不把计划说成发布成功。
5. **确认范围**：
   - 用户明确给定标题、名称、权限时沿用，不重复问无关问题。
   - 首次发布没有名称：根据标题建议一个不超过 32 位的英文／数字／连字符名称，
     请用户确认。不要默认创建一个与已有文章不同的新作品来绕过冲突。
   - 首次文章未指定权限：使用私密；已有文章未指定权限：保持现有范围。
   - 检测到敏感内容而用户希望公开或登录用户可见时，先让用户确认脱敏或改为私密。
   - `internal` 表示**本站登录账号**，不是公司全员；`public` 表示匿名访问。
6. **执行一次**：去掉 `--dry-run` 运行。使用实际返回的访问地址，报告当前可见范围。
   超时或不明确失败时，先用 `list --json` 或读作品状态，不盲目重发。
   本地记录与线上版本不同会停止上传，文件内容与此次上传摘要不同会停止发布；
   请用户确认并核对，不删除记录绕过。
7. **给出结果**：说“文章已发布”并提供真实链接；如果只是生成或检查，只说
   “已生成本地页面”／“发布计划已检查”。源码保存和权限以服务器响应为准。

## 常用例子

发布一篇文章，仅本站登录用户可见：

```sh
ruby .comate/skills/neocities-publish/scripts/publish.rb article articles/demo.md \
  --slug demo-article --visibility internal --tags '文章, 示例' --dry-run
```

用户已经授权发布、计划无误并有本站认证时，再去掉 `--dry-run` 执行。
更新同一文章可以不传 `--slug`，从 `.neocities.json` 复用原地址：

```sh
ruby .comate/skills/neocities-publish/scripts/publish.rb article articles/demo.md --dry-run
```

只生成本地页面：

```sh
ruby .comate/skills/neocities-publish/scripts/publish.rb render articles/demo.md --output article-preview
```

设置简介或标签，不发新版本：

```sh
ruby .comate/skills/neocities-publish/scripts/publish.rb settings demo-article \
  --description '更新后的简介' --tags '文章, CLI'
```

## 边界与失败处理

- `.env`、密钥、隐藏目录、存储数据不能进入发布包；不要改名后再上传。
- 目录混入敏感文件时，先准备只含可发布文件的新目录，不能自动删除原文件。
- 权限不足：停止，不换名称、账号或发布平台来绕过。
- 本地记录损坏或冲突：保留记录并说明问题，不自动覆盖它。
- 新文章 front matter 可设置首次权限；更新时只用用户本轮明确的
  `--visibility` 改权限，避免旧文件使作品从私密变公开。
- 本技能没有评论、收藏、协作者、企业群、模型代理或 POPO Runtime 能力。
- `--no-state` 是显式无记录方式，不把它当作绕过冲突的默认选项。

详细命令、front matter 和资源规则见 `references/commands.md`。

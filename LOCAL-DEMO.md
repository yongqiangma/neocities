# works-publish 本地演示

这是 `works-publish` 分支的开发环境，不是生产部署。网站只绑定本机
`127.0.0.1:9292`；PostgreSQL 和 Redis 使用独立的 Compose 数据卷，不公开端口。
配置及演示账号仅供本地使用，不启动邮件、截图等后台任务。

## 启动与停止

首次使用需要 Docker Desktop（或 Docker Engine + Compose）。下载分支后，在仓库根目录执行：

```sh
docker compose -f compose.local.yml build web
docker compose -f compose.local.yml run --rm --no-deps web ruby local-demo/configure.rb
docker compose -f compose.local.yml up -d
```

初始化脚本基于仓库的 `config.yml.template` 生成开发／测试配置，使用随机本地
会话密钥，只在 `config.yml` 不存在时创建，不覆盖已有配置。它不会配置生产服务。
配置文件已被 Git 忽略，请勿提交真实凭据。

以后依赖变更时可执行 `docker compose -f compose.local.yml up -d --build`。

已有镜像时：

```sh
docker compose -f compose.local.yml up -d
docker compose -f compose.local.yml logs --tail=80 web
docker compose -f compose.local.yml stop
```

数据库 migration 在应用启动时自动运行。请保留根目录 `config.yml`，
它已被 Git 忽略，只包含本地配置及第三方服务占位值。

## 演示数据

本地账号：`localdemo`，密码：`LocalDemo2026!`。不要用于线上服务。

```sh
docker compose -f compose.local.yml exec -T web bundle exec ruby local-demo/seed.rb
docker compose -f compose.local.yml exec -T \
  -e WORK_HOST=http://127.0.0.1:9292 \
  -e WORK_USER=localdemo -e 'WORK_PASS=LocalDemo2026!' \
  web ruby bin/work publish works-demo local-demo/work --title '作品发布功能演示'
```

- 公开目录：http://127.0.0.1:9292/works
- 作品首页：http://127.0.0.1:9292/w/works-demo/
- 作品子页面：http://127.0.0.1:9292/w/works-demo/about/
- 登录页：http://127.0.0.1:9292/signin

当前已增加浏览器作品管理：

- 我的作品：http://127.0.0.1:9292/my/works
- 创建作品：http://127.0.0.1:9292/my/works/new
- 演示作品管理：http://127.0.0.1:9292/my/works/works-demo
- 演示作品详情：http://127.0.0.1:9292/works/works-demo

登录后支持创建私密草稿、修改标题/简介/中文标签、上传文件或整个网站目录、
在线编辑文本、预览草稿、发布固定版本、撤回、历史版本回滚和指定查看用户。
作品广场支持关键词、标签和排序；源码下载由作者开关控制，只包含已发布版本。
原来的 `bin/work` 与作品 API 仍可使用。

## Markdown 文章与项目 skill

现已支持 `bin/work article` 直接渲染并发布 Markdown、`render` 仅生成文章 HTML，
以及简介、标签、可见范围、版本说明和 `.neocities.json` 发布记录。
新文章默认私密，更新未指定的权限保持服务器当前值。
使用命令、资源安全规则和项目专用 `neocities-publish` skill 见
[ARTICLE-PUBLISHING.md](ARTICLE-PUBLISHING.md)。

## 存储与权限

- 草稿在 `storage/works/<作品名>/draft`，不可变版本在
  `storage/works/<作品名>/versions/<版本键>`，均不属于公开静态文件目录。
- 原有已发布作品会在首次启动时迁移到私有存储并生成 v1，不删除作品内容。
- 新建网页草稿默认仅自己可见。原 CLI 的默认公开行为保留，以兼容旧调用。
- 可见范围有仅自己、指定用户、本站登录用户、公开访问。这里的“登录用户”
  不代表已接入企业 SSO 或如流群。
- 作品读取检查覆盖 HTML、CSS、JS、子页面和下载；撤回或撤销授权后立即拒绝新请求。
- 隔离页面的资源使用签名、HttpOnly、限定作品路径且 10 分钟有效的读取 Cookie，
  不授予平台管理权；账号会话撤销、版本切换、查看授权移除会使其失效。
  Chrome 本机 loopback 已验证；非本机部署必须使用 HTTPS。
- 版本累计文件大小不能超过作品的现有存储配额；草稿编辑器限 UTF-8 文本 1 MB。
- 编辑草稿不修改当前版本，恢复发布旧版本也不覆盖草稿。
- 生产环境仍应将作品服务与管理服务部署到独立域名。

示例是本次创建的本地展示内容，不是历史线上数据。

将以上发布命令中的 `publish works-demo local-demo/work --title ...`
替换为 `list` 可查询作品，替换为 `unpublish works-demo` 可撤回；
撤回后作品页面返回 404，再次发布可恢复。

本地开发环境不提供生产 ClamAV 扫描及完整邮件、付款、截图等外部服务。
不要将该配置直接部署到公网。

## 验证

先在这个独立 Compose 数据库中创建测试库（只需一次）：

```sh
docker compose -f compose.local.yml exec -T db createdb -U neocities neocities_test
```

针对性回归只使用 `config.yml` 中的 `neocities_test` 数据库：

```sh
docker compose -f compose.local.yml exec -T web bundle exec ruby -e \
  'require "./tests/works_tests"; require "./tests/work_publication_tests"; require "./tests/site_file_tests"'
```

本地配置生成器的独立测试：

```sh
docker compose -f compose.local.yml run --rm --no-deps web bundle exec ruby tests/local_config_tests.rb
```

测试环境会重建测试库，不要将 `test.database` 指向实际业务数据库。
使用本机 Chrome 的浏览器检查（Node.js 22+），生成截图到 `local-demo/`：

```sh
node local-demo/verify-platform.mjs
```

浏览器检查需要 macOS 的 Google Chrome，使用临时 profile，完成后自动清理，
不访问 POPO。它会创建本地测试作品，最后撤回发布，草稿与版本保留在我的作品中。
默认目录列表可包含其他授权作品；请仅在开发环境使用此脚本。
评论、收藏、复制作品、AI/模型代理、运行时数据和企业群授权不属于本次 MVP。

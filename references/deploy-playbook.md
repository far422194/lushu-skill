# 部署手册

把静态站发布出去的三条路径。**先选场景，再看对应章节。**

---

## 0. 选场景

| 类目      | A. 没有服务器           | B. 有服务器（机器空闲）     | C. 有服务器（已有生产服务）   |
| ------- | ------------------ | ----------------- | ----------------- |
| 托管方     | Cloudflare Workers | 自己的 nginx / Caddy | 自己的 nginx / Caddy |
| 要不要运维   | 不需要                | 需要（系统更新、续期、防火墙）   | 需要，且要顾及现有服务       |
| HTTPS   | 自动，Cloudflare 签发   | 自动（Let's Encrypt） | 同 B               |
| 域名要求    | 域名须托管在 Cloudflare  | 任意 DNS 服务商        | 同 B               |
| 成本      | 静态请求免费且不限量         | 服务器成本             | 服务器成本             |
| 与其他服务隔离 | 天然隔离               | 天然隔离              | **需要刻意解耦**，见第 3 节 |
| 适合      | 纯静态站、不想运维          | 已有机器、想完全自控        | 机器上已跑着别的东西        |

**决策顺序**：没有服务器 → A。有服务器 → 先侦察机器上有没有别的生产服务在跑： 没有 → B；有 → C。
**操作服务器原则**：不跟用户索要服务器root账户及密码，引导用户通过SSH私钥方式建立链接。

不要在没侦察清楚前就开始装东西。

---

## 1. 场景 A：没有服务器 → Cloudflare Workers

Cloudflare Workers 的 Static Assets 能力可以直接托管一整个静态目录， 不需要写 Worker 代码，也不需要服务器。

### 1.1 前提

- 一个 Cloudflare 账号
- 要用自定义域名的话，该域名必须已作为 zone 托管在 Cloudflare（DNS 走 Cloudflare）
- 本机有 Node.js（用 `npx wrangler` 即可，不必全局安装）

### 1.2 最小配置

在站点目录的**上一级**建 `wrangler.jsonc`：
```
 {  
   "$schema": "./node_modules/wrangler/config-schema.json",  
   "name": "my-site",  
   // 填当天日期  
   "compatibility_date": "2026-12-06",  
   "assets": {  
     "directory": "./site"  
   }  
 }
```

关键点：

- **纯静态站不需要 `main`**，即不需要 Worker 脚本。`main` 只在 assets-only Worker 里可省略。 不写 `main` 时，请求命中静态文件就直接返回，**不调用 Worker 代码，也就不计费**。
- `name` 是 Worker 名，会决定默认的 `<name>.<subdomain>.workers.dev` 地址。
- `compatibility_date` 填当天日期。

`assets` 支持的字段（按需加）：

|字段|可选值|默认|用途|
|---|---|---|---|
|`directory`|路径|—|静态文件目录|
|`binding`|字符串|—|在 Worker 代码里引用资源，**只有写了 `main` 才有用**|
|`base_path`|路径|`/`|资源挂载的 URL 前缀|
|`html_handling`|`auto-trailing-slash` / `force-trailing-slash` / `drop-trailing-slash` / `none`|`auto-trailing-slash`|HTML 请求的斜杠重定向行为|
|`not_found_handling`|`single-page-application` / `404-page` / `none`|`none`|未命中资源时怎么办|
|`run_worker_first`|`boolean` 或路由模式数组|`false`|是否让 Worker 先于静态资源执行|

`not_found_handling` 的选择：
- 多页静态站 → 保持默认 `none`（未命中返回 404）
- 单页应用 → `single-page-application`（未命中返回 200 + `index.html`）
- 想要自定义 404 页 → `404-page`（需放一个 `404.html`，返回 404 状态码）

### 1.3 排除不该上传的文件

Wrangler 会上传 `directory` 里的所有文件。站点目录里如果混进了 `.DS_Store`、`._*`、`node_modules`、构建缓存，会被一起发到线上。

建一个 `.assetsignore`（语法同 `.gitignore`）：
```
node_modules
.DS_Store
._*
*.map
```

更稳妥的做法是**只把要发布的文件放进 `site/`**，别把源码和产物混在一个目录。

### 1.4 认证

交互式（会开浏览器）：
```
npx wrangler login
```

非交互 / 自动化：设置环境变量，**不要把 token 写进脚本或提交到版本库**。
```
export CLOUDFLARE_API_TOKEN=<你的 API Token>
export CLOUDFLARE_ACCOUNT_ID=<你的 Account ID>
npx wrangler deploy
```

Wrangler 认的环境变量：`CLOUDFLARE_API_TOKEN`（API Token，用于 CI/CD 等自动化）、 `CLOUDFLARE_ACCOUNT_ID`（账号 ID）、`CLOUDFLARE_API_KEY` + `CLOUDFLARE_EMAIL`（旧式认证）。 旧变量 `CF_API_TOKEN` / `CF_ACCOUNT_ID` 已废弃。

### 1.5 部署与自定义域名
```
npx wrangler deploy
```

绑定自定义域名（Cloudflare 会自动建 DNS 记录并签发证书，不用手动改 DNS）：
```
{
  "name": "my-site",
  "compatibility_date": "2026-12-06",
  "assets": { "directory": "./site" },
  "routes": [
    { "pattern": "www.example.com", "custom_domain": true }
  ]
}
```

改完再跑一次 `npx wrangler deploy`。

自定义域名的限制：

- 必须是已激活的 Cloudflare zone
- **不能建在已有 CNAME 记录的主机名上**——要先删掉那条 CNAME
- 不支持通配符 DNS，请求必须精确匹配该主机名
- `www` 和根域名是两条独立的 Custom Domain，要两个都能访问得各配一条， 或用 Cloudflare 的 Redirect Rules 做跳转
- 删除 Custom Domain 时，**关联的证书不会自动删除**，需到 SSL/TLS → Edge Certificates 手动清理

### 1.6 计费与限制

- **静态资源请求免费且不限量**，存储也不额外收费
- 只有请求命中 Worker 脚本（SSR、`run_worker_first` 等）才按 Workers 计价
- 免费版每个 Worker 版本最多 **20,000 个文件**，单个文件 **25 MiB**；付费版 100,000 个文件
- 免费版 Worker 脚本请求上限 100,000 次/天（UTC 零点重置），超了返回 Error 1027

### 1.7 场景 A 的坑

|坑|说明|应对|
|---|---|---|
|`assets.bucket is a required field`|Wrangler 版本太旧|升级到 3.78.10 以上；要吃到提高后的文件数上限需 4.34.0+|
|部署后资源 404|版本偏移：HTML 和它引用的资源可能来自不同版本|给资源文件名加内容哈希，或等版本传播完成再验证|
|Safari 播放视频异常|静态资源带 `Range` 头时返回 200 全量，不是 206|需要 Range 支持的路径用 `run_worker_first` 转到 Worker 里处理|
|免费版突然 429|用了 `run_worker_first`，命中模式的请求必定调用 Worker，超免费额度就 429|纯静态站不要开 `run_worker_first`|
|证书看着没问题但访问不到|主机名上残留旧 CNAME|删掉旧 CNAME 再加 Custom Domain|

### 1.8 一键脚本

```
scripts/deploy_cloudflare.sh ./site my-site www.example.com
```

脚本会生成 `wrangler.jsonc` 与 `.assetsignore`、清理 `._*`、执行部署并校验。 脚本不内置任何账号信息，认证靠上面 1.4 的环境变量或已登录的 `wrangler login`。

---

## 2. 场景 B：有服务器，机器上没有别的生产服务

### 2.1 侦察

```
# SSH 能不能连（端口常常不是 22）
ssh -i <私钥路径> -p <PORT> -o BatchMode=yes <USER>@<HOST> 'whoami; hostname; cat /etc/os-release | head -2'

# 有没有 Web 服务在跑、谁占了 80/443
ssh ... 'ss -lntp | head -20; systemctl is-active nginx caddy 2>/dev/null'

# 有没有 Docker 栈
ssh ... 'docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.Status}}" 2>/dev/null || echo "(无 docker)"'

# 防火墙状态
ssh ... 'systemctl is-active firewalld ufw 2>/dev/null; firewall-cmd --list-ports 2>/dev/null; ufw status 2>/dev/null'

# 磁盘
ssh ... 'df -h / | tail -1'
```

**如果发现 80/443 已被占用、或有 Docker 生产栈在跑 → 转到第 3 节。**

### 2.2 放行端口

```
# CentOS / RHEL / Rocky
firewall-cmd --permanent --add-service=http --add-service=https && firewall-cmd --reload

# Ubuntu / Debian
ufw allow 'Nginx Full'     # 或 ufw allow 80/tcp && ufw allow 443/tcp
```

### 2.3 方案 B-1：Caddy（推荐，配置最少）

Caddy 默认自动申请并续期 Let's Encrypt 证书，不需要额外配 certbot。

**裸机 systemd 方式：**
```
# 装 Caddy（以 CentOS Stream 9 为例，其他系统见 caddyserver.com/docs/install）
dnf install -y 'dnf-command(copr)'
dnf copr enable @caddy/caddy -y
dnf install -y caddy

# 放站点文件
mkdir -p /srv/my-site
# ...把 site/ 传上来（见第 7 节）...

# 写配置
cat > /etc/caddy/Caddyfile <<'EOF'
www.example.com {
	root * /srv/my-site
	encode zstd gzip

	@static {
		path /assets/*
	}
	header @static {
		Cache-Control "public, max-age=604800"
	}

	header {
		X-Content-Type-Options "nosniff"
		Referrer-Policy "strict-origin-when-cross-origin"
		Strict-Transport-Security "max-age=31536000; includeSubDomains"
	}

	file_server
}
EOF

caddy validate --config /etc/caddy/Caddyfile    # 校验，不过不重启
systemctl reload caddy                          # 已有 Caddy 时用 reload，零中断
```

**Docker 方式：**
```
# /home/my-site-deploy/docker-compose.yml
services:
  caddy:
    image: caddy:2-alpine
    container_name: my-site-caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"     # HTTP/3
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - /srv/my-site:/srv/my-site:ro     # 站点文件只读挂载，别只用 docker cp
      - caddy_data:/data                  # 证书持久化，避免重启反复签发触发 ACME 限流
      - caddy_config:/config
    healthcheck:
      test: ["CMD", "wget", "-q", "-T", "5", "-O", "/dev/null", "http://127.0.0.1:2019/config/"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 10s

volumes:
  caddy_data:
  caddy_config:
```

**只有 IP、没有域名**时不能签证书，显式写 `http://`：
```
http://<服务器IP> {
	root * /srv/my-site
	encode zstd gzip
	file_server
}
```

### 2.4 方案 B-2：nginx

nginx 不自动签证书，需要配 certbot。
```
# 装 nginx
dnf install -y nginx        # 或 apt install -y nginx
```

站点配置 `/etc/nginx/conf.d/my-site.conf`：
```
server {
    listen 80;
    listen [::]:80;
    server_name www.example.com;

    root /srv/my-site;
    index index.html;

    # 压缩
    gzip on;
    gzip_vary on;
    gzip_min_length 256;
    gzip_types text/plain text/css application/javascript application/json
               image/svg+xml application/xml;

    # 静态资源缓存
    location /assets/ {
        expires 7d;
        add_header Cache-Control "public, max-age=604800";
    }

    # 安全响应头
    add_header X-Content-Type-Options "nosniff" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    # 多页静态站：找不到就是 404
    location / {
        try_files $uri $uri/ =404;
    }

    # 单页应用改成：try_files $uri $uri/ /index.html;

    # 自定义 404
    error_page 404 /404.html;
    location = /404.html { internal; }
}
```

```
nginx -t                       # 校验，不过不重启  
systemctl reload nginx         # 用 reload 而不是 restart，零中断
```

**签证书**（DNS 必须已解析到本机，80 端口可达）：
```
dnf install -y certbot python3-certbot-nginx     # 或 apt install certbot python3-certbot-nginx
certbot --nginx -d www.example.com --agree-tos -m <联系邮箱> --non-interactive
# certbot 会改 nginx 配置并设置自动续期定时任务
certbot renew --dry-run       # 验证续期能跑通
```

### 2.5 校验
```
# 服务器本地（注意 Host 头必须正确，否则匹配不到 server_name）
curl -s -o /dev/null -w "%{http_code}\n" -H "Host: www.example.com" http://127.0.0.1/

# 外部
curl -s -o /dev/null -w "%{http_code}\n" https://www.example.com/
curl -s -o /dev/null -w "http: %{http_code} -> %{redirect_url}\n" http://www.example.com/

# 证书
echo | openssl s_client -connect 127.0.0.1:443 -servername www.example.com 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```

---

## 3. 场景 C：服务器上已有生产服务在跑

**核心约束：80/443 只有一份，已被现有入口占用。**

### 3.1 先侦察清楚
```
ssh ... 'docker ps --format "table {{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.Status}}"; docker compose ls'
ssh ... 'docker network ls'
ssh ... 'find / -maxdepth 5 -iname "Caddyfile*" -o -maxdepth 5 -iname "*.conf" -path "*nginx*" 2>/dev/null | head'
ssh ... 'ls -la /home/*/deploy/ /etc/caddy/ /etc/nginx/conf.d/ 2>/dev/null'
ssh ... 'grep -rE "^DOMAIN|^BIND_HOST" /home/*/deploy/.env 2>/dev/null; ls -la /home/*/deploy/certs/ 2>/dev/null'
```

必须搞清：现有入口是 nginx 还是 Caddy、配置文件在哪、证书在哪、 现有服务监听在哪个端口、容器网络叫什么名字。

### 3.2 三种走法

|方案|做法|代价|
|---|---|---|
|**C-1. 独立入口栈接管 80/443**（推荐）|新建自己的 compose + 配置，容器独占 80/443；把现有域名的反代规则搬过来；停掉原入口容器|切换时现有域名中断几秒；改动了生产入口配置（务必先备份）|
|C-2. 独立栈 + 非标端口|新栈监听 8443 等端口，现有服务完全不动|访问地址带端口|
|C-3. 复用现有入口|在现有配置里加一个站点块|现有入口容器重启时本站跟着中断|

方案 C-1 下，「现有服务的应用/数据库容器重启」不会影响本站——这是用户最常担心的点， 交付时要明确说明这一点。

### 3.3 方案 C-1 的文件布局

```
/home/<site>-deploy/
├── Caddyfile            # 本站 + 原有域名的反代
├── docker-compose.yml   # 独占 80/443
└── certs/               # 沿用原有的 origin 证书（如有）
```

站点文件放宿主机 `/home/<site>-site/`，以只读卷挂进容器。 
**不要只用 `docker cp`**——容器重建就丢了。
```
services:
  edge-caddy:
    image: caddy:2-alpine
    container_name: <site>-edge-caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "443:443/udp"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./certs:/etc/caddy/certs:ro
      - /home/<site>-site:/srv/<site>:ro
      - edge_caddy_data:/data     # 证书持久化，避免重启反复签发触发 ACME 限流
      - edge_caddy_config:/config
    networks:
      - <existing-network>        # 反代现有服务时必须加入其容器网络
    healthcheck:
      test: ["CMD", "wget", "-q", "-T", "5", "-O", "/dev/null", "http://127.0.0.1:2019/config/"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 10s

networks:
  <existing-network>:
    external: true
    name: <实际网络名>     # 用 docker network ls 查，形如 <project>_<network>

volumes:
  edge_caddy_data:
  edge_caddy_config:
```

### 3.4 切换步骤（每步都要校验）

```
# 1. 本地写好配置，上传
tar czf - Caddyfile docker-compose.yml | ssh ... 'mkdir -p /home/<site>-deploy/certs && tar xzf - -C /home/<site>-deploy'

# 2. 拷证书（如沿用现有 origin cert），收紧权限
ssh ... 'cp -a /home/<existing>/deploy/certs/origin.{pem,key} /home/<site>-deploy/certs/
         chmod 700 /home/<site>-deploy/certs; chmod 600 /home/<site>-deploy/certs/origin.key'

# 3. 上传后先校验，校验不过绝不切换
ssh ... 'cd /home/<site>-deploy && docker compose config >/dev/null && echo "compose OK"
         docker run --rm -v /home/<site>-deploy/Caddyfile:/etc/caddy/Caddyfile:ro \
           -v /home/<site>-deploy/certs:/etc/caddy/certs:ro \
           caddy:2-alpine caddy validate --config /etc/caddy/Caddyfile'

# 4. 备份现有配置（打时间戳）
ssh ... 'cd /home/<existing>/deploy
         && cp -a Caddyfile.docker Caddyfile.docker.bak.$(date +%Y%m%d%H%M%S)
         && cp -a docker-compose.caddy.yml docker-compose.caddy.yml.bak.$(date +%Y%m%d%H%M%S)'

# 5. 去掉现有入口的端口映射（防止以后抢 80/443）
#    保留服务定义、只删 ports 段——这样即使有人再 up 也不会冲突

# 6. 停旧入口、起新入口
ssh ... 'docker stop <old-caddy> && docker rm <old-caddy>
         cd /home/<site>-deploy && docker compose up -d && sleep 6 && docker ps'

# 7. 本地校验（Host 头必须正确）
ssh ... 'curl -s -o /dev/null -w "本站: %{http_code}\n" -k --resolve <本站域名>:443:127.0.0.1 https://<本站域名>/
         curl -s -o /dev/null -w "原服务: %{http_code}\n" -k --resolve <原域名>:443:127.0.0.1 https://<原域名>/'

# 8. 重启本站容器，确认持久化生效（证书不应重新签发）
ssh ... 'docker restart <site>-edge-caddy && sleep 8
         docker logs <site>-edge-caddy 2>&1 | grep -c "certificate obtained"'
```

**在线 reload 是不重启容器的零中断做法**（仅在复用现有容器时适用）：
```
docker exec <caddy-container> caddy validate --config /etc/caddy/Caddyfile
docker exec <caddy-container> caddy reload --config /etc/caddy/Caddyfile
```

### 3.5 向用户交代清楚

交付时必须写明：
- 架构上本站与现有服务**已经没有依赖**（现有服务的应用/数据库重启不影响本站）
- 对现有服务做了哪些改动、备份在哪、怎么回滚
- **没有验证的部分**：不要为了验证去重启别人的生产容器，从架构上说明即可

---

## 4. 域名与证书

|情况|做法|
|---|---|
|Cloudflare Workers + Custom Domain|Cloudflare 自动建 DNS 和证书，无需手动操作|
|有域名、未开 CDN 代理|Caddy / certbot 走 HTTP-01，需 80 端口可达且 DNS 已解析|
|有域名、开了 Cloudflare 代理（橙云）|TLS-ALPN-01 会失败（流量不直达源站），Caddy 自动回退 HTTP-01。确认日志出现 `certificate obtained`|
|沿用现有 Cloudflare Origin Certificate|拷 `origin.pem` / `origin.key` 到新栈，站点块写 `tls /etc/caddy/certs/origin.pem /etc/caddy/certs/origin.key`。日志里的 `no OCSP stapling` 警告对 origin cert 是正常的|
|只有 IP、没有域名|只能 HTTP，没有证书。可加 `http://<IP> { … }` 备用入口|

Let's Encrypt 证书有效期 90 天，Caddy 和 certbot 都会自动续期。 **务必持久化证书目录**（Caddy 的 `/data` 卷），否则容器重建会反复签发并触发 ACME 限流。

**验证域名解析要在服务器上执行**——本机沙箱的 DNS 可能返回代理地址，结论不可信：
```
ssh ... 'getent hosts www.example.com; dig +short www.example.com @8.8.8.8; curl -s -m 8 https://api.ipify.org'
```

---

## 5. 信息安全约定

- **私钥、API Token、服务器地址、账号名一律不写进 skill、脚本、配置文件或版本库。** 文档里只用 `<私钥路径>`、`<HOST>`、`<USER>` 这类占位。
- 脚本只使用私钥的**路径**，绝不读取、打印、复制私钥内容。
- 凭据通过环境变量传入，不写进命令行历史。
- 优先用普通用户 + sudo；只有在确实需要时才用 root。
- 服务器上的证书私钥权限收紧到 `600`，证书目录 `700`。
- 部署完成后不要在日志或回复里回显凭据。

---

## 6. 禁区清单

|禁区|后果|正确做法|
|---|---|---|
|没侦察就装 nginx / Caddy|可能和现有服务抢 80/443，把生产服务搞挂|先 `ss -lntp` + `docker ps`|
|从 `.bak.*` 还原带 `ports` 的旧 compose 并 `up`|端口冲突，新入口起不来|还原前先确认端口段已移除|
|对现有服务栈执行 `docker compose down`|会删除容器网络；新入口失去网络 → 现有域名 502（**本站静态站不受影响**）|停服务只用 `stop` / `restart`|
|只用 `docker cp` 放站点文件|容器重建后站点丢失|用只读卷挂载宿主机目录|
|不备份就改生产入口配置|无法回滚|改前 `cp -a` 打时间戳备份|
|配置改完不 validate 就 reload / restart|语法错误导致服务起不来|`caddy validate` / `nginx -t` / `docker compose config` 先过|
|macOS 打包后不清理 `._*`|AppleDouble 文件被当静态资源发出去|传输后 `find <dir> -name '._*' -delete`|
|把整个项目目录传给 Workers|`node_modules`、`.DS_Store` 一起上线，还可能撞文件数上限|用 `.assetsignore`，或只传 `site/`|
|依赖本机 DNS 判断解析|沙箱返回代理地址，结论错误|在服务器上 `getent` / `dig @8.8.8.8`|
|为了验证去重启别人的生产容器|可能造成生产事故|从架构上说明无依赖，实测范围限定在本站|

---

## 7. 日常更新

**场景 A（Workers）**：
```
npx wrangler deploy
```

**场景 B / C（服务器）**：
```
cd <本地站点目录> && tar czf - . | ssh -p <PORT> <USER>@<HOST> \
  'tar xzf - -C /srv/my-site && find /srv/my-site -name "._*" -delete'
```

或用脚本（预检、清理、可选后置命令、校验都包好了）：
```
DEPLOY_HOST=<HOST> DEPLOY_PORT=<PORT> DEPLOY_USER=<USER> \
DEPLOY_KEY=<私钥路径> DEPLOY_DIR=/srv/my-site \
scripts/deploy_static.sh ./site
```

覆盖式同步**不会删除**远端多余的旧文件。删了本地文件后要在服务器上手动清理， 或改用 `rsync --delete`（需服务器装了 rsync）。

---

## 8. 交付前必须验证

- [ ]  站点返回 200；http 能跳 https（场景 B/C）或直接是 https（场景 A）
- [ ]  证书 subject / 有效期正确；重启容器后证书未重新签发
- [ ]  静态资源（CSS / JS / 图片）逐个 200，没有 404
- [ ]  真实无头浏览器访问线上地址：图片全部加载、无横向溢出、无 JS 报错 （用 `scripts/verify_site.cjs`）
- [ ]  场景 C：现有域名仍 200，其日志里仍能看到真实用户流量
- [ ]  `docker ps -a` 无异常残留容器
- [ ]  交付说明里写清架构、对现有服务的影响、备份位置、已知限制
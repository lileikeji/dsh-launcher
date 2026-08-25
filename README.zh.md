# dsh-launcher

**[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 的 Windows 启动器**:启动 Web 服务器、向**多主机中继代理**( relay broker )注册、建立用于远程访问的 SSH 反向隧道,并打开浏览器 —— 全部通过一个 `launch-dsh.ps1` 完成。

从 DeepSeek Harness 分支的启动工作流中抽取并清理:**未硬编码任何部署密钥** —— 所有敏感信息均来自环境变量。

## 功能

1. 向中继代理注册本机(`POST /_relay/register`,携带加入令牌 join token)。
2. 将分配到的公共基础 URL 写入 `~/.dsh/settings.yaml`(`remote-web-ui.publicBaseUrl`)。
3. 启动 `pnpm dsh web`(等待就绪,首次运行约 90 秒)。
4. 建立 SSH 反向隧道,使公共 URL 能够到达本地端口。
5. 打开浏览器。

## 环境变量(必需)

| 变量 | 含义 |
|---|---|
| `DSH_RELAY_HOST` | 中继代理的 SSH 主机(必需) |
| `DSH_RELAY_API` | 中继代理的注册端点,例如 `https://your-domain/_relay/register`(必需) |
| `DSH_RELAY_KEY_PATH` | 中继用户 SSH 私钥的绝对路径(必需) |
| `DSH_RELAY_USER` | SSH 用户(默认 `root`) |
| `DSH_RELAY_JOIN_TOKEN` | 首次注册所用的加入令牌(或运行 `scripts/setup-dsh-public-relay.ps1`) |
| `DSH_TRUSTED_HOST` | 传递给 `--trusted-host` 的主机(默认 `localhost`) |

## 用法

```powershell
# 先设置你的环境变量,然后执行
powershell -ExecutionPolicy Bypass -File launch-dsh.ps1
```

## 中继部分的工作原理

中继代理(参见 [dsh-relay-broker](https://github.com/lileikeji/dsh-relay-broker))会为本机分配一个稳定的公共端口;启动器随后执行:

```
ssh -i <key> -N -T -o BatchMode=yes -o ExitOnForwardFailure=yes \
    -R 127.0.0.1:<relayPort>:127.0.0.1:3081 <user>@<relayHost>
```

从而让远程 Web UI 流量到达本地服务器,而无需暴露本地端口。创建新隧道之前,同一端口的过期隧道会被先停止。

## 许可证

MIT

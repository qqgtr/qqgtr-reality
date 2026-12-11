# Reality Agent

一键部署 **无域名 VLESS + Reality + uTLS + Vision** 节点的精简脚本。

支持 Xray-core 与 sing-box 双核心可选，无需域名、无需证书、无需 Nginx。

> 本项目是 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent) 的精简衍生版本，采用 AGPL-3.0 协议。

## 特性

- **无需域名和证书** — Reality 协议直连 IP 部署
- **双核心可选** — Xray-core 或 sing-box，安装时自由选择
- **按大洲选域名** — 七大洲分组，标注国家，延迟更低
- **域名已筛选** — 剔除 Cloudflare 代理域名与 GFW 屏蔽域名
- **手动输入** — 支持自行指定目标域名，含格式校验与可用性预检
- **SNI 白名单防护** — Xray 核心保留 guard 规则，防止被当作开放代理滥用
- **用户管理** — 支持多用户增删、查看账号、分享链接与二维码

## 安装

```bash
bash <(curl -sL https://raw.githubusercontent.com/qqgtr/qqgtr-reality/main/install.sh)
```

或下载后本地执行：

```bash
wget https://raw.githubusercontent.com/qqgtr/qqgtr-reality/main/install.sh
chmod +x install.sh
./install.sh
```

安装完成后可用 `reality` 快捷方式再次运行。

### 环境要求

| 项目 | 要求 |
|---|---|
| 权限 | root |
| 系统 | Debian / Ubuntu / CentOS / Alpine |
| 架构 | x86_64 / aarch64 |

依赖（curl、wget、unzip、jq、tar）会自动安装。

## 菜单说明

```
1.一键安装无域名Reality    # 首次安装，可选核心与机房大洲
2.查看账号                 # 分享链接、明文参数、二维码
3.添加用户
4.删除用户
5.更新核心
6.查看日志
7.卸载
```

安装过程中会依次询问：核心类型（Xray-core / sing-box）、机房所在大洲、目标域名（序号 / 手动输入 / 回车随机）。

## 支持的协议

**VLESS + Reality + uTLS + Vision**（TCP 传输）

## 机房大洲与域名

安装时选择 VPS 所在大洲，脚本提供该区域的候选目标域名：

| 大洲 | 候选域名 | 覆盖国家 |
|---|---|---|
| 亚洲 | 4 | 日本、中国香港、韩国、中国台湾 |
| 欧洲 | 6 | 英国、法国、荷兰、瑞典、德国、俄罗斯 |
| 北美洲 | 4 | 美国 |
| 南美洲 | 4 | 巴西 |
| 大洋洲 | 4 | 澳大利亚、新西兰 |
| 非洲 | 2 | 肯尼亚、南非 |
| 中东 | 2 | 沙特阿拉伯、阿曼 |

选择方式：输入序号、直接输入域名、或回车随机。

### 域名筛选标准

候选域名均经过以下检测：

- 支持 TLS 1.3，握手稳定
- 非 Cloudflare 代理域名
- 非中国大陆 GFW 屏蔽域名
- 证书链长度满足 ML-DSA-65 要求（Xray 核心）

> GFW 屏蔽策略会变化。若节点连接异常，可用菜单选项 8 手动更换域名。

## 两种核心的差异

| | Xray-core | sing-box |
|---|---|---|
| 入站结构 | dokodemo 转发 + VLESS | 单 VLESS 直连 |
| ML-DSA-65 | 支持 | 不支持（自动跳过） |
| 配置校验 | `xray run -test` | `sing-box merge` + `check` |

## 卸载

菜单选项 7，或手动清理：

```bash
systemctl disable --now xray.service sing-box.service 2>/dev/null
rm -rf /etc/v2ray-agent /etc/systemd/system/{xray,sing-box}.service /usr/bin/reality
```

## 免责声明

本项目仅用于学习与研究网络技术。请遵守所在地区法律法规，不得用于非法用途。使用者需自行承担因使用本项目产生的一切后果。

## 许可证

[AGPL-3.0](LICENSE)

本项目基于 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent)（AGPL-3.0）精简重写，保留原项目的许可证条款。

# Changelog

## 0.1.0 (2026-12-19)


### Features

* **auth:** add password sign-in ([#6](https://github.com/iaaaaaaaaaaan/postie/issues/6)) ([2a5d949](https://github.com/iaaaaaaaaaaan/postie/commit/2a5d949c08e531a69e2da52c7737db09dbc8f109))
* **auth:** sign in with OIDC ([#15](https://github.com/iaaaaaaaaaaan/postie/issues/15)) ([8388974](https://github.com/iaaaaaaaaaaan/postie/commit/8388974ababf608864c744df2749698dd8a4d25a))
* **brand:** make the postie character the logo and the favicon ([#27](https://github.com/iaaaaaaaaaaan/postie/issues/27)) ([01f7819](https://github.com/iaaaaaaaaaaan/postie/commit/01f7819f2943b55f3949f424ae06fb143b5dd200))
* **connections:** replace the Liquid template with a flow of steps ([#18](https://github.com/iaaaaaaaaaaan/postie/issues/18)) ([f6d80c8](https://github.com/iaaaaaaaaaaan/postie/commit/f6d80c8d11793152d20711a83317ec383a27f572))
* **deliveries:** keep and show every attempt of a delivery ([#26](https://github.com/iaaaaaaaaaaan/postie/issues/26)) ([5cf3d87](https://github.com/iaaaaaaaaaaan/postie/commit/5cf3d879b5f3ead88c98469468ede0c83845796e))
* **deliveries:** retry Slack deliveries and recover lost jobs ([#20](https://github.com/iaaaaaaaaaaan/postie/issues/20)) ([c1e7bcf](https://github.com/iaaaaaaaaaaan/postie/commit/c1e7bcf9c38cf704f04675990a2dcfb984628bab))
* **destinations:** open issues, fill queues and store objects ([#44](https://github.com/iaaaaaaaaaaan/postie/issues/44)) ([80235ab](https://github.com/iaaaaaaaaaaan/postie/commit/80235ab6326ddeacaa2e91e1bc4c5e2c95c7048e))
* **destinations:** reach the chats and mailboxes of a team ([#40](https://github.com/iaaaaaaaaaaan/postie/issues/40)) ([971cb0b](https://github.com/iaaaaaaaaaaan/postie/commit/971cb0bcd0671075cfc431e3b4eb7d7e2d4fdd15))
* **destinations:** send signed requests to an HTTP endpoint ([#37](https://github.com/iaaaaaaaaaaan/postie/issues/37)) ([a18996a](https://github.com/iaaaaaaaaaaan/postie/commit/a18996aa3982d1f39f638fff425b399692a2ad67))
* **hooks:** receive webhooks ([#9](https://github.com/iaaaaaaaaaaan/postie/issues/9)) ([2a3f6b5](https://github.com/iaaaaaaaaaaan/postie/commit/2a3f6b515e972d6f0ac2ddca0405b818debf3302))
* **scim:** provision users with SCIM ([#16](https://github.com/iaaaaaaaaaaan/postie/issues/16)) ([effdbd6](https://github.com/iaaaaaaaaaaan/postie/commit/effdbd6350cfc351e6f61e091c89067bfdc7c291))
* **security:** add a content security policy ([#10](https://github.com/iaaaaaaaaaaan/postie/issues/10)) ([192effd](https://github.com/iaaaaaaaaaaan/postie/commit/192effdbb62fb126b8f1186e6f4f833d5e1c74fe))
* **slack:** send webhooks to Slack ([#12](https://github.com/iaaaaaaaaaaan/postie/issues/12)) ([aedf2db](https://github.com/iaaaaaaaaaaan/postie/commit/aedf2db9309069fd8a51f4a09337e1cfe675c861))
* **sources:** check the signature of a webhook and keep refused requests ([#36](https://github.com/iaaaaaaaaaaan/postie/issues/36)) ([8c23999](https://github.com/iaaaaaaaaaaan/postie/commit/8c23999ab9577a1b39f08788e393c34210667b6f))
* **sources:** take webhooks the way senders really send them ([#39](https://github.com/iaaaaaaaaaaan/postie/issues/39)) ([d1f22e9](https://github.com/iaaaaaaaaaaan/postie/commit/d1f22e9b6d85b924588584cd379e32e906eac230))
* **sources:** watch a URL that sends no webhooks ([#42](https://github.com/iaaaaaaaaaaan/postie/issues/42)) ([a25ce7d](https://github.com/iaaaaaaaaaaan/postie/commit/a25ce7d59ec6e7be8f519878be43a9aefa3c5935))
* **ui:** add components and accessibility checks ([#4](https://github.com/iaaaaaaaaaaan/postie/issues/4)) ([41f1eee](https://github.com/iaaaaaaaaaaan/postie/commit/41f1eeefed27a2f69fea1068cb7b9aadac965b4c))
* **ui:** give every screen the Paper look ([#35](https://github.com/iaaaaaaaaaaan/postie/issues/35)) ([4e717e6](https://github.com/iaaaaaaaaaaan/postie/commit/4e717e6b16d5c5fcd98572d3efea2bc269d20306))
* **wire:** make the wire the first screen ([#38](https://github.com/iaaaaaaaaaaan/postie/issues/38)) ([fd4bd6d](https://github.com/iaaaaaaaaaaan/postie/commit/fd4bd6d95f12939aed590435c110404f5824ca01))


### Bug Fixes

* **auth:** keep the token of a password link out of the log ([#13](https://github.com/iaaaaaaaaaaan/postie/issues/13)) ([d725e32](https://github.com/iaaaaaaaaaaan/postie/commit/d725e32a436127b503d8c9fc363ac8448907e10e))
* **ci:** unblock required checks on main ([#6](https://github.com/iaaaaaaaaaaan/postie/issues/6)) ([575a00a](https://github.com/iaaaaaaaaaaan/postie/commit/575a00ab8689faf3c09cc96ba59ea9c09281b999))
* **deliveries:** end every wait for someone else in time ([#48](https://github.com/iaaaaaaaaaaan/postie/issues/48)) ([5003719](https://github.com/iaaaaaaaaaaan/postie/commit/5003719df569f6e2691cda5e5a38804f0d1b8adb))
* **deploy:** start the image and Kamal from credentials and documented settings ([#19](https://github.com/iaaaaaaaaaaan/postie/issues/19)) ([ee3d281](https://github.com/iaaaaaaaaaaan/postie/commit/ee3d281910e38603fd5cb046fd67ea3b598027a4))
* **deps:** bump crass from 1.0.9 to 1.0.10 ([#33](https://github.com/iaaaaaaaaaaan/postie/issues/33)) ([eebe7e8](https://github.com/iaaaaaaaaaaan/postie/commit/eebe7e8f93b5e57d04fdacd1bc0b338e46abb53d))
* **destinations:** give a saved secret to no other place ([#46](https://github.com/iaaaaaaaaaaan/postie/issues/46)) ([5d87a0a](https://github.com/iaaaaaaaaaaan/postie/commit/5d87a0a3db485e3c94d27935dbe3cbaad2d1a552))
* **destinations:** settle the details of issues and buckets ([#47](https://github.com/iaaaaaaaaaaan/postie/issues/47)) ([83c22ed](https://github.com/iaaaaaaaaaaan/postie/commit/83c22ed3adf18ae6ffdb78860bb13033775376f4))
* **destinations:** treat the user of an endpoint as a secret ([#45](https://github.com/iaaaaaaaaaaan/postie/issues/45)) ([48a951e](https://github.com/iaaaaaaaaaaan/postie/commit/48a951eeb8aa8173b400adf46088794e66ba2f2d))
* **hooks:** accept webhook bodies up to 10 MiB ([#25](https://github.com/iaaaaaaaaaaan/postie/issues/25)) ([d8d7883](https://github.com/iaaaaaaaaaaan/postie/commit/d8d7883b28aa2ad04a6f8682601e4510bc55fc18))
* **ui:** reset the copy message and the menu after Back ([#11](https://github.com/iaaaaaaaaaaan/postie/issues/11)) ([9f0928d](https://github.com/iaaaaaaaaaaan/postie/commit/9f0928d0c13b7fdf6527d4fe7be181b66c9ca357))
* **wire:** keep an open page from falling behind ([#49](https://github.com/iaaaaaaaaaaan/postie/issues/49)) ([6d2c6ff](https://github.com/iaaaaaaaaaaan/postie/commit/6d2c6ff9bf5f4eb64744f360c4b29b685566b375))

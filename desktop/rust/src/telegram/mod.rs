pub mod filter;
pub mod models;
pub mod mtproto;
pub mod mtproto_media;
pub mod session;
pub mod web;

#[cfg(test)]
mod tests {
    use super::filter::{evaluate_post, heuristic, suggest_rules};
    use super::models::{TgButton, TgChannel, TgDeepLink, TgMediaKind, TgPost, TgRule, TgRuleKind};
    use super::session::{JsonFileSession, MtprotoCredentials};
    use super::web::{parse_channel_page, parse_embed_error, parse_landing_page};
    use grammers_session::Session;

    #[test]
    fn channel_normalize_handles_urls_mentions_and_rejects_reserved_or_bot_links() {
        assert_eq!(TgChannel::normalize("durov"), Some("durov".into()));
        assert_eq!(TgChannel::normalize("@AV16899"), Some("AV16899".into()));
        assert_eq!(
            TgChannel::normalize("https://t.me/s/AV16899?before=100"),
            Some("AV16899".into())
        );
        assert_eq!(
            TgChannel::normalize("https://t.me/AV16899/456"),
            Some("AV16899".into())
        );
        assert_eq!(
            TgChannel::normalize("t.me/telegram_news"),
            Some("telegram_news".into())
        );
        // Reject invites, private `/c/`, reserved paths, and bot `?start=` links
        assert_eq!(TgChannel::normalize("https://t.me/+AbCdEf123"), None);
        assert_eq!(TgChannel::normalize("https://t.me/joinchat/AbCdEf123"), None);
        assert_eq!(TgChannel::normalize("https://t.me/c/123456789/42"), None);
        assert_eq!(TgChannel::normalize("https://t.me/addstickers/pack"), None);
        assert_eq!(TgChannel::normalize("https://t.me/proxy?server=1.2.3.4"), None);
        assert_eq!(TgChannel::normalize("https://t.me/FilesBot?start=vid_998"), None);
    }

    #[test]
    fn deeplink_router_classifies_channels_posts_bots_invites_private_chats_and_mentions() {
        assert_eq!(
            TgDeepLink::parse("https://t.me/AV16899"),
            Some(TgDeepLink::Channel {
                username: "AV16899".into(),
                msg_id: None
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/s/AV16899"),
            Some(TgDeepLink::Channel {
                username: "AV16899".into(),
                msg_id: None
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/AV16899/123"),
            Some(TgDeepLink::Channel {
                username: "AV16899".into(),
                msg_id: Some(123)
            })
        );
        assert_eq!(
            TgDeepLink::parse("tg://resolve?domain=AV16899&post=88"),
            Some(TgDeepLink::Channel {
                username: "AV16899".into(),
                msg_id: Some(88)
            })
        );
        assert_eq!(
            TgDeepLink::parse("@AV16899"),
            Some(TgDeepLink::Channel {
                username: "AV16899".into(),
                msg_id: None
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/ShowFileBot?start=ep_42"),
            Some(TgDeepLink::Bot {
                bot: "ShowFileBot".into(),
                payload: "ep_42".into(),
                mode: "start".into()
            })
        );
        assert_eq!(
            TgDeepLink::parse("tg://resolve?domain=ShowFileBot&start=ep_42"),
            Some(TgDeepLink::Bot {
                bot: "ShowFileBot".into(),
                payload: "ep_42".into(),
                mode: "start".into()
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/+XyZ_123-abc"),
            Some(TgDeepLink::Invite {
                hash: "XyZ_123-abc".into(),
                url: "https://t.me/+XyZ_123-abc".into()
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/joinchat/Hash99"),
            Some(TgDeepLink::Invite {
                hash: "Hash99".into(),
                url: "https://t.me/+Hash99".into()
            })
        );
        assert_eq!(
            TgDeepLink::parse("tg://join?invite=JoinHash77"),
            Some(TgDeepLink::Invite {
                hash: "JoinHash77".into(),
                url: "https://t.me/+JoinHash77".into()
            })
        );
        assert_eq!(
            TgDeepLink::parse("https://t.me/c/1987654321/55"),
            Some(TgDeepLink::PrivateChat {
                raw_chat_id: 1_987_654_321,
                chat_id: -1_001_987_654_321,
                msg_id: Some(55)
            })
        );
        assert_eq!(
            TgDeepLink::parse("tg://privatepost?channel=1987654321&post=55"),
            Some(TgDeepLink::PrivateChat {
                raw_chat_id: 1_987_654_321,
                chat_id: -1_001_987_654_321,
                msg_id: Some(55)
            })
        );
        // Reserved and non-Telegram external links return None so external escape hatches stay untouched
        assert_eq!(
            TgDeepLink::parse("https://t.me/share/url?url=https://x.com"),
            None
        );
        assert_eq!(TgDeepLink::parse("https://t.me/addstickers/animals"), None);
        assert_eq!(TgDeepLink::parse("https://example.com/AV16899"), None);
    }

    #[test]
    fn web_html_parser_extracts_info_media_large_video_placeholder_and_utf16_text_links() {
        let html = r#"
        <html>
          <head><link rel="prev" href="/s/demo_chan?before=101"></head>
          <body>
            <div class="tgme_channel_info">
              <i class="tgme_page_photo_image"><img src="https://cdn4.telesco.pe/file/avatar.jpg"></i>
              <div class="tgme_channel_info_header_title"><span>短剧精选频道</span></div>
              <div class="tgme_channel_info_header_username"><a href="https://t.me/demo_chan">@demo_chan</a></div>
              <div class="tgme_channel_info_counter">
                <span class="counter_value">58.2K</span>
                <span class="counter_type">subscribers</span>
              </div>
              <div class="tgme_channel_info_description">每日更新高清短剧<br>欢迎订阅</div>
            </div>

            <div class="tgme_widget_message_wrap">
              <div class="tgme_widget_message" data-post="demo_chan/102">
                <div class="tgme_widget_message_author"><span class="tgme_widget_message_from_author">短剧君</span></div>
                <a class="tgme_widget_message_video_player not_supported" href="https://t.me/demo_chan/102">
                  <i class="tgme_widget_message_video_thumb" style="background-image:url('https://cdn4.telesco.pe/file/thumb102.jpg')"></i>
                  <time class="message_video_duration">12:34</time>
                </a>
                <div class="tgme_widget_message_text js-message_text">
                  🔥 第1集：<a href="https://t.me/AV16899/123">点击观看</a> 或关注 <a href="https://t.me/AV16899">@AV16899</a>
                </div>
                <div class="tgme_widget_message_inline_keyboard">
                  <a class="tgme_widget_message_inline_button" href="https://t.me/DramaBot?start=vip_102">取片机器人</a>
                </div>
                <span class="tgme_widget_message_views">12.4K</span>
                <time datetime="2026-05-01T12:00:00+00:00"></time>
              </div>
            </div>
          </body>
        </html>
        "#;

        let page = parse_channel_page(html, "demo_chan");
        let info = page.info.expect("channel info parsed");
        assert_eq!(info.username, "demo_chan");
        assert_eq!(info.title, "短剧精选频道");
        assert_eq!(info.subscribers, "58.2K");
        assert_eq!(info.about, "每日更新高清短剧\n欢迎订阅");
        assert_eq!(page.before, Some(101));
        assert_eq!(page.posts.len(), 1);

        let post = &page.posts[0];
        assert_eq!(post.msg_id, 102);
        assert_eq!(post.views, "12.4K");
        assert_eq!(post.media.len(), 1);
        // >20MB video on t.me/s/ has `video == None` so UI dynamically resolves via MTProto on tap!
        assert_eq!(post.media[0].kind, TgMediaKind::Video);
        assert_eq!(post.media[0].video, None);
        assert_eq!(post.media[0].duration, 12 * 60 + 34);
        assert_eq!(post.buttons.len(), 1);
        assert_eq!(post.buttons[0].text, "取片机器人");

        // Verify UTF-16 `textLinks` match exact substring slices (including surrogate-pair emoji 🔥!)
        assert_eq!(post.text_links.len(), 2);
        let units: Vec<u16> = post.text.encode_utf16().collect();
        let link0 = &post.text_links[0];
        let label0 = String::from_utf16(&units[link0.offset..link0.offset + link0.length]).unwrap();
        assert_eq!(label0, "点击观看");
        assert_eq!(link0.url, "https://t.me/AV16899/123");

        let link1 = &post.text_links[1];
        let label1 = String::from_utf16(&units[link1.offset..link1.offset + link1.length]).unwrap();
        assert_eq!(label1, "@AV16899");
        assert_eq!(link1.url, "https://t.me/AV16899");

        // Verify landing & embed restriction helpers
        let landing_html = r#"<div class="tgme_page_title"><span>Restricted Hub</span></div><div class="tgme_page_extra">100K subscribers</div>"#;
        let landing = parse_landing_page(landing_html, "restricted").unwrap();
        assert_eq!(landing.title, "Restricted Hub");
        let embed_html = r#"<div class="tgme_widget_message_error">This channel can't be displayed because it was used to spread pornographic content.</div>"#;
        assert!(parse_embed_error(embed_html).unwrap().contains("敏感/成人内容"));
    }

    #[test]
    fn filter_rules_and_ad_heuristics_block_spam_and_keep_genuine_posts() {
        let mut spam_post = TgPost::empty("movie_chan", 10);
        spam_post.text = "🔥 首充送彩金，USDT 提款秒到，立即点击下方入口注册".into();
        spam_post.buttons.push(TgButton {
            text: "立即注册领福利".into(),
            url: "https://bet888.example.org/reg".into(),
        });
        let v = heuristic(&spam_post);
        assert!(v.blocked, "gambling + external CTA button must be blocked");

        let mut clean_post = TgPost::empty("movie_chan", 11);
        clean_post.text = "《长风渡》全集 4K 修复版合集更新".into();
        clean_post.buttons.push(TgButton {
            text: "打开取片机器人".into(),
            url: "https://t.me/MovieFilesBot?start=cf_4k".into(),
        });
        assert!(
            !heuristic(&clean_post).blocked,
            "own-channel post with ?start= bot button must NOT be flagged as ad"
        );

        let rules = vec![
            TgRule {
                id: "r1".into(),
                kind: TgRuleKind::Domain,
                pattern: "*.spam.net".into(),
                channel: None,
                enabled: true,
            },
            TgRule {
                id: "r2".into(),
                kind: TgRuleKind::Regex,
                pattern: r"商务合作\s*@\w+".into(),
                channel: Some("movie_chan".into()),
                enabled: true,
            },
        ];
        let mut dom_post = TgPost::empty("other_chan", 12);
        dom_post.links = vec!["https://promo.spam.net/landing".into()];
        assert!(evaluate_post(&dom_post, &rules, false, true).blocked);

        let mut re_post = TgPost::empty("movie_chan", 13);
        re_post.text = "本频道长期接单，商务合作 @ad_manager".into();
        assert!(evaluate_post(&re_post, &rules, false, true).blocked);

        let suggested = suggest_rules(&spam_post);
        assert!(suggested
            .iter()
            .any(|r| r.kind == TgRuleKind::Domain && r.pattern == "bet888.example.org"));
    }

    #[tokio::test]
    async fn pure_rust_json_session_and_creds_roundtrip_atomically() {
        let dir = std::env::temp_dir().join(format!("idj_tg_sess_test_{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();

        assert!(MtprotoCredentials::validate_and_new("0", "abcd", "").is_err());
        assert!(MtprotoCredentials::validate_and_new("12345", "not_32_hex", "").is_err());
        let creds = MtprotoCredentials::validate_and_new(
            "123456",
            "aaaa0000aaaa0000aaaa0000AAAA0000",
            "127.0.0.1:7890",
        )
        .unwrap();
        assert_eq!(creds.socks_proxy, "socks5://127.0.0.1:7890");
        creds.save(&dir).unwrap();
        let loaded = MtprotoCredentials::load(&dir).unwrap();
        assert_eq!(loaded.api_id, 123456);
        assert_eq!(loaded.api_hash, "aaaa0000aaaa0000aaaa0000aaaa0000"); // gitleaks:allow

        let sess_path = dir.join("tg_mtproto_session.json");
        let sess = JsonFileSession::open_or_create(sess_path.clone());
        assert!(!sess.has_auth_key());
        sess.set_home_dc_id(4).await.unwrap();
        let mut dc4 = sess.dc_option(4).unwrap().unwrap();
        dc4.auth_key = Some([0x5A; 256]);
        sess.set_dc_option(&dc4).await.unwrap();

        let reopened = JsonFileSession::open_or_create(sess_path);
        assert!(reopened.has_auth_key());
        assert_eq!(reopened.home_dc_id().unwrap(), 4);
        assert_eq!(
            reopened.dc_option(4).unwrap().unwrap().auth_key,
            Some([0x5A; 256])
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}

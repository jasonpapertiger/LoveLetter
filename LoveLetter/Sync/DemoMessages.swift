import Foundation

/// Bodies for the demo threads seeded in `DemoData`. One script per thread id, oldest message first.
extension DemoData {
    private struct Line {
        let from: String
        let to: String
        var cc = ""
        /// How long before the thread's last message this one was sent.
        let hoursBefore: Double
        let body: String
        var html: String? = nil
        var unread = false
        /// Newsletters: their List-Unsubscribe options.
        var unsubscribe: ListUnsubscribe? = nil
        /// A draft saved in Gmail (not sent).
        var draft = false
    }

    private static func list(_ header: String, oneClick: Bool) -> ListUnsubscribe? {
        ListUnsubscribe.parse(header: header, post: oneClick ? "List-Unsubscribe=One-Click" : nil)
    }

    static func messages(threadId: String, lastDate: Date) -> [ThreadMessage] {
        // Stress threads borrow the scripts (text, HTML, attachments) of the regular demo threads.
        let scriptId = threadId.hasPrefix("stress-")
            ? "demo-\((Int(threadId.dropFirst(7)) ?? 0) % 14 + 1)" : threadId
        guard let script = scripts[scriptId] else { return [] }
        return script.enumerated().map { index, line in
            ThreadMessage(id: "\(threadId)-\(index + 1)",
                          from: line.from,
                          to: line.to,
                          date: lastDate.addingTimeInterval(-line.hoursBefore * 3600),
                          bodyText: line.body,
                          bodyHTML: line.html,
                          attachments: (demoAttachments["\(scriptId)-\(index + 1)"] ?? []).map { name in
                              MessageAttachment(id: "\(threadId)-\(index + 1)-\(name)", filename: name,
                                                mimeType: name.hasSuffix(".pdf") ? "application/pdf" : "image/jpeg",
                                                size: bundledSize(name), bundledName: name)
                          },
                          isUnread: line.unread,
                          ccContacts: line.cc.isEmpty ? [] : line.cc.components(separatedBy: ", ").map(EmailContact.named),
                          unsubscribe: line.unsubscribe,
                          isDraft: line.draft)
        }
    }

    /// Demo attachments by message id (files in Resources/Samples).
    private static let demoAttachments: [String: [String]] = [
        "demo-4-4": ["Q1 notes.pdf"],
        "demo-8-3": ["Specimen.jpg"],
    ]

    private static func bundledSize(_ name: String) -> Int {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: base, withExtension: ext),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return 0 }
        return size
    }

    private static let scripts: [String: [Line]] = baseScripts.merging(htmlScripts) { a, _ in a }
        .merging(longScripts) { a, _ in a }.merging(archivedScripts) { a, _ in a }

    /// Already archived or deleted, so Archive and Trash have something in them.
    private static let archivedScripts: [String: [Line]] = [
        "demo-18": [
            Line(from: "Sam Okafor", to: "me", hoursBefore: 2, body: """
            Tickets are booked: the 9:40 train on the 14th, back on the 17th. I put the confirmation in your inbox.
            """),
            Line(from: "me", to: "Sam Okafor", hoursBefore: 0, body: """
            Perfect. I'll bring the good thermos.
            """),
        ],
        "demo-19": [
            Line(from: "Ana Ruiz", to: "me", hoursBefore: 0, body: """
            Offsite agenda, final: one morning, three questions, no slides. Lunch at the long table.
            """),
        ],
        // A reply as Gmail sends it: HTML, a signature, the earlier message quoted underneath.
        "demo-21": [
            Line(from: "Rowan Hale", to: "me", hoursBefore: 0, body: """
            Here's the reading list for the spring. I kept it short.
            """, html: """
            <div dir="ltr">Here's the reading list for the spring. I kept it short.<div><br></div><div><br></div><div><br></div>\
            <div>The full list lives here: <a href="https://example.com/reading/spring-2027/the-full-list-with-notes?ref=mail">https://example.com/reading/spring-2027/the-full-list-with-notes?ref=mail</a></div>\
            <div><br></div><div>See you Thursday.</div><div><br></div>-- <br><div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature">\
            <div><font face="arial, sans-serif">Rowan Hale</font></div><div><font face="arial, sans-serif" color="#666666">Editor, The Back Table</font></div></div></div><br>\
            <div class="gmail_quote gmail_quote_container"><div dir="ltr" class="gmail_attr">On Mon, Nov 9, 2026 at 9:14 AM me &lt;me@example.com&gt; wrote:<br></div>\
            <blockquote class="gmail_quote" style="margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex">\
            <div dir="ltr">Could you send the spring list when you have it?</div></blockquote></div>
            """),
        ],
        // Marketing that's nearly all remote images, with a sliver of text: the case that collapsed to nothing.
        "demo-22": [
            Line(from: "Paperleaf Rewards", to: "me", hoursBefore: 0, body: """
            You've earned a reward. Member since 2024. Rewards balance: $10.00.
            """, html: """
            <html><body style="margin:0;height:100%;background:#f4f4f4"><center><table width="100%" height="100%" cellpadding="0" cellspacing="0" bgcolor="#f4f4f4" style="height:100%"><tr><td align="center">\
            <table width="600" cellpadding="0" cellspacing="0" bgcolor="#ffffff" style="width:600px;background-color:#ffffff !important">\
            <tr><td><img src="https://images.example.com/header.png" width="600" height="90" alt="Paperleaf"></td></tr>\
            <tr><td><img src="https://images.example.com/hero.jpg" width="600" height="320" alt="You've earned a reward"></td></tr>\
            <tr><td style="padding:16px 24px;font:14px Arial;color:#555">Member since 2024<br>Rewards balance: $10.00</td></tr>\
            <tr><td height="24" style="font-size:0;line-height:0">&nbsp;</td></tr>\
            <tr><td><img src="https://images.example.com/spacer.gif" width="1" height="1"></td></tr>\
            <tr><td><a href="https://example.com/shop"><img src="https://images.example.com/cta.png" width="600" height="140" alt="Shop now"></a></td></tr>\
            <tr><td><img src="https://images.example.com/footer.png" width="600" height="160" alt=""></td></tr>\
            </table></td></tr></table></center></body></html>
            """, unsubscribe: list("<https://example.com/unsubscribe>", oneClick: true)),
        ],
        // Transactional: a light-gray backdrop with padding, a white card with a dark top rule, and the footer on
        // the gray outside the card (so the wrapper chain branches before the card).
        "demo-23": [
            Line(from: "Lantern Transit", to: "me", hoursBefore: 0, body: """
            Your trip receipt. Harbor St to Elm Park, $14.20.
            """, html: """
            <html><body style="margin:0;padding:0;background-color:#eeeeee"><div style="display:none;max-height:0;overflow:hidden">Your receipt for this morning\u{2019}s trip.</div><table width="100%" cellpadding="0" cellspacing="0" bgcolor="#eeeeee" style="background-color:#eeeeee;padding:32px 0"><tr><td align="center" style="padding-bottom:12px;font:bold 16px Helvetica,Arial;color:#222">LANTERN</td></tr><tr><td align="center">\
            <table width="100%" cellpadding="0" cellspacing="0"><tr><td height="24">&nbsp;</td></tr><tr><td align="center">\
            <table width="600" cellpadding="0" cellspacing="0" bgcolor="#ffffff" style="width:600px;background:#ffffff;border-top:4px solid #222222">\
            <tr><td style="padding:28px 32px 8px;font:22px Helvetica,Arial;color:#222">Thanks for riding</td></tr>\
            <tr><td style="padding:0 32px 20px;font:14px Helvetica,Arial;color:#666">Monday, November 16 &middot; 8:42 AM</td></tr>\
            <tr><td style="padding:0 32px"><table width="100%" cellpadding="0" cellspacing="0" style="font:15px Helvetica,Arial;color:#222">\
            <tr><td style="padding:8px 0">Harbor St to Elm Park</td><td align="right">$12.80</td></tr>\
            <tr><td style="padding:8px 0">Booking fee</td><td align="right">$1.40</td></tr>\
            <tr><td style="padding:12px 0;border-top:1px solid #ddd;font-weight:bold">Total</td><td align="right" style="border-top:1px solid #ddd;font-weight:bold">$14.20</td></tr>\
            </table></td></tr>\
            <tr><td style="padding:20px 32px 32px;font:13px Helvetica,Arial;color:#666">Charged to the card ending in 0000.</td></tr>\
            </table></td></tr><tr><td height="24">&nbsp;</td></tr></table></td></tr>\
            <tr><td align="center" style="padding:16px 0 40px;font:12px Helvetica,Arial;color:#999">Lantern Transit &middot; 1 Example Way &middot; <a href="https://example.com/help" style="color:#999">Help</a></td></tr>\
            </table></body></html>
            """),
        ],
        // Cold pitches (made up): a stranger selling dev help, and lead generation.
        "demo-25": [
            Line(from: "Arjun Mehta", to: "me", hoursBefore: 0, body: """
            Hi there, I came across Paper Tiger's work and loved the Northwind site.

            We're a white-label Webflow team helping agencies with overflow dev work. Would you be open to a quick \
            15-minute call next week to see if we could help?
            """, unread: true),
        ],
        "demo-26": [
            Line(from: "Lena Brooks", to: "me", hoursBefore: 0, body: """
            Hey, quick question: who handles lead generation at your studio?

            We help creative agencies book 10 to 20 qualified calls a month. Worth a chat?
            """, unread: true),
        ],
        // A reply drafted in another app and saved to Gmail, not sent yet.
        "demo-24": [
            Line(from: "Theo Park", to: "me", hoursBefore: 3, body: """
            Are we still on for the print shop visit on Friday? They close at four.
            """),
            Line(from: "me", to: "Theo Park", hoursBefore: 0, body: """
            Friday works. Could we meet there at two, so we have time to look through the paper samples
            """, draft: true),
        ],
        "demo-20": [
            Line(from: "Weekly Digest", to: "me", hoursBefore: 0, body: """
            Your week in numbers: 42 emails, 9 replies, 3 starred. Most-read hour: 8am.
            """),
        ],
    ]

    /// A long conversation (12 messages, three people, one unread in the middle) for the conversation view.
    private static let longScripts: [String: [Line]] = [
        "demo-15": [
            Line(from: "Mara Ellison", to: "Rowan Hale, me", cc: "Theo Park", hoursBefore: 300, body: """
            Book club for next year: I'd like us to pick fewer books and actually finish them.

            Twelve felt like a lot. What if we did eight, with a long gap in the summer?
            """),
            Line(from: "Rowan Hale", to: "Mara Ellison, me", hoursBefore: 280, body: """
            Eight sounds right. I'd also love one book a year that none of us would pick on our own.
            """),
            Line(from: "me", to: "Mara Ellison, Rowan Hale", hoursBefore: 260, body: """
            Agreed on eight. I'll start a list we can all add to, and we vote in January.
            """),
            Line(from: "Mara Ellison", to: "Rowan Hale, me", hoursBefore: 230, body: """
            Adding two to the list: something short by Ursula Le Guin, and a book of letters.

            Letters feel right for winter.
            """),
            Line(from: "Rowan Hale", to: "Mara Ellison, me", hoursBefore: 200, body: """
            A book of letters is a lovely idea. 84, Charing Cross Road, maybe? It's short and it's kind.
            """),
            Line(from: "Mara Ellison", to: "Rowan Hale, me", hoursBefore: 170, body: """
            Yes to that one. Also, can we keep meeting at the café? The back table is ours now.
            """, unread: true),
            Line(from: "me", to: "Mara Ellison, Rowan Hale", hoursBefore: 140, body: """
            The café works. I'll ask them about the first Thursday of each month.
            """),
            Line(from: "Rowan Hale", to: "Mara Ellison, me", hoursBefore: 110, body: """
            First Thursdays are good for me, except in March. I'm away the whole first week.
            """),
            Line(from: "Mara Ellison", to: "Rowan Hale, me", hoursBefore: 80, body: """
            Then March can be the second Thursday. One exception won't hurt anyone.
            """),
            Line(from: "me", to: "Mara Ellison, Rowan Hale", hoursBefore: 50, body: """
            The café said yes to first Thursdays, and they'll hold the back table from seven.

            I put the dates in a shared calendar.
            """),
            Line(from: "Rowan Hale", to: "Mara Ellison, me", hoursBefore: 24, body: """
            Perfect. I've already started the Le Guin. It's very good and very quiet.
            """),
            Line(from: "Mara Ellison", to: "Rowan Hale, me", hoursBefore: 0, body: """
            Final list is in. Eight books, first Thursdays, the back table.

            See you both in January. Bring a pencil; I want us to write in the margins this year.
            """),
        ],
    ]

    private static let htmlScripts: [String: [Line]] = [
        "demo-13": [
            Line(from: "The Slow Reader", to: "me", hoursBefore: 0, body: """
            Issue 42: On margins. Why the empty space around a page is doing more work than you think.
            """, html: """
            <html><head><style>
              body { margin: 0; font-family: Helvetica, Arial, sans-serif; color: #2b2622; }
              a { color: #9c3b26; }
              .col h3 { font-family: Georgia, serif; font-size: 18px; margin: 14px 0 6px; color: #2b2622; }
              .col p { font-size: 14px; line-height: 21px; margin: 0; color: #4a423b; }
              .button { display: inline-block; background: #9c3b26; color: #ffffff !important; padding: 12px 22px;
                        border-radius: 22px; text-decoration: none; font-size: 14px; font-weight: bold; }
            </style></head>
            <body>
              <table width="600" align="center" cellpadding="0" cellspacing="0" style="width:600px;margin:0 auto">
                <tr><td style="padding:0 0 14px;font-size:11px;color:#8a8079;letter-spacing:1px">
                  ISSUE 42 &middot; NOVEMBER &middot; <a href="https://example.com/archive" style="color:#8a8079">READ ONLINE</a></td></tr>
                <tr><td bgcolor="#2f3b33" style="background-color:#2f3b33;padding:28px 32px;border-radius:10px 10px 0 0">
                  <div style="font-family:Georgia,serif;font-size:13px;letter-spacing:3px;color:#c9d4c3">THE SLOW READER</div>
                  <div style="font-family:Georgia,serif;font-size:34px;line-height:40px;color:#ffffff;margin-top:8px">On margins</div>
                  <div style="font-size:14px;color:#c9d4c3;margin-top:8px">The empty space is doing more work than you think.</div></td></tr>
                <tr><td style="height:220px;background:linear-gradient(135deg,#e9d9bd 0%,#d8b98c 45%,#a8754b 100%);border-radius:0 0 10px 10px">
                  <div style="margin:0 auto;width:240px;height:150px;margin-top:35px;background:#fbf6ec;border-radius:4px;
                              box-shadow:12px 0 0 #f3ead9"><div style="padding:26px 30px">
                    <div style="height:6px;background:#d9cdb9;margin-bottom:9px"></div>
                    <div style="height:6px;background:#d9cdb9;margin-bottom:9px;width:80%"></div>
                    <div style="height:6px;background:#d9cdb9;margin-bottom:9px"></div>
                    <div style="height:6px;background:#d9cdb9;width:60%"></div></div></div></td></tr>
                <tr><td style="padding:26px 4px 6px;font-family:Georgia,serif;font-size:17px;line-height:27px;color:#2b2622">
                  Margins give the eye somewhere to rest, a place for the thumb to hold the book, and a quiet frame that
                  tells you where reading begins. This week: three small experiments, and a book that gets it right.</td></tr>
                <tr><td style="padding:10px 0 4px"><table width="100%" cellpadding="0" cellspacing="0"><tr>
                  <td class="col" width="50%" valign="top" style="padding-right:14px">
                    <div style="height:120px;border-radius:8px;background:linear-gradient(160deg,#cfd8cc,#8fa58d)"></div>
                    <h3>Measure the edge</h3>
                    <p>How far does the text sit from the edge of your phone? Most apps give it less room than a paperback.</p></td>
                  <td class="col" width="50%" valign="top" style="padding-left:14px">
                    <div style="height:120px;border-radius:8px;background:linear-gradient(160deg,#ead6c6,#c48f6c)"></div>
                    <h3>Bottom-heavy pages</h3>
                    <p>In well-made books the bottom margin is larger than the top. Look at three on your shelf tonight.</p></td>
                </tr></table></td></tr>
                <tr><td align="center" style="padding:28px 0 10px">
                  <a class="button" href="https://example.com/margins">Read the full essay</a></td></tr>
                <tr><td style="padding:24px 0 0;border-top:1px solid #ebe4da;font-size:11px;line-height:17px;color:#9a9089" align="center">
                  You are receiving this because you subscribed to The Slow Reader.<br>
                  <a href="https://example.com/unsubscribe" style="color:#9a9089">Unsubscribe</a> &middot;
                  <a href="https://example.com/prefs" style="color:#9a9089">Preferences</a></td></tr>
              </table>
              <script>alert("tracking")</script>
            </body></html>
            """, unsubscribe: list("<https://example.com/slow-reader/unsubscribe?u=42>, <mailto:leave@example.com?subject=unsubscribe>",
                                   oneClick: true)),
        ],
        "demo-14": [
            Line(from: "Juniper Books", to: "me", hoursBefore: 0, body: """
            Receipt for order 4821. The Elements of Typographic Style, $32.00. Total $36.40.
            """, html: """
            <html><body style="font-family:Arial,sans-serif;background:#f4f4f4">
              <table width="100%" cellpadding="0" cellspacing="0" style="background:#f4f4f4"><tr><td align="center">
                <table width="560" cellpadding="12" cellspacing="0" style="background:#ffffff;border:1px solid #ddd">
                  <tr><td colspan="3"><h2 style="margin:0">Thank you for your order</h2>
                    <p style="color:#666;margin:6px 0 0">Order 4821 &middot; Placed November 9</p></td></tr>
                  <tr style="background:#fafafa"><th align="left">Item</th><th align="center">Qty</th><th align="right">Price</th></tr>
                  <tr><td>The Elements of Typographic Style</td><td align="center">1</td><td align="right">$32.00</td></tr>
                  <tr><td>Brown paper wrapping</td><td align="center">1</td><td align="right">$0.00</td></tr>
                  <tr><td>Shipping</td><td></td><td align="right">$4.40</td></tr>
                  <tr><td><strong>Total</strong></td><td></td><td align="right"><strong>$36.40</strong></td></tr>
                  <tr><td colspan="3" style="color:#666">Questions? <a href="https://example.com/help">Write to us</a>.</td></tr>
                </table>
              </td></tr></table>
              <form action="https://example.com/survey"><input type="text" name="q"><button>Rate us</button></form>
            </body></html>
            """),
        ],
        "demo-16": [
            Line(from: "Fernwood Supply Co.", to: "me", hoursBefore: 0, body: """
            The winter desk sale. 20% off notebooks, pens and lamps through Sunday.
            """, html: """
            <html><body style="margin:0;background:#efe9e1;font-family:Avenir,Helvetica,Arial,sans-serif;color:#1f2a2e">
              <table width="100%" cellpadding="0" cellspacing="0" bgcolor="#efe9e1"><tr><td align="center" style="padding:20px 0">
              <table width="620" cellpadding="0" cellspacing="0" style="width:620px;background:#ffffff;border-radius:12px">
                <tr><td align="center" style="padding:22px 0;font-size:15px;letter-spacing:4px;font-weight:bold">FERNWOOD</td></tr>
                <tr><td align="center" bgcolor="#1f3a3d" style="background:#1f3a3d;padding:44px 30px;color:#ffffff">
                  <div style="font-size:12px;letter-spacing:3px;color:#a8c7c4">THROUGH SUNDAY</div>
                  <div style="font-size:40px;line-height:46px;font-weight:bold;margin:10px 0">The winter desk sale</div>
                  <div style="font-size:16px;color:#d6e4e2;margin-bottom:26px">20% off notebooks, pens and lamps. Free shipping over $40.</div>
                  <a href="https://example.com/sale" style="display:inline-block;background:#f2c14e;color:#1f2a2e;padding:14px 30px;
                     border-radius:6px;text-decoration:none;font-weight:bold;font-size:15px">Shop the sale</a></td></tr>
                <tr><td style="padding:30px 30px 10px">
                  <table width="100%" cellpadding="0" cellspacing="0"><tr>
                    <td width="33%" align="center" valign="top" style="padding:0 8px">
                      <div style="height:130px;border-radius:8px;background:linear-gradient(150deg,#d9c3a5,#a37b54)"></div>
                      <div style="font-weight:bold;margin-top:12px">Linen notebook</div>
                      <div style="color:#7a8487;font-size:13px;margin:4px 0 10px"><s>$24</s> &nbsp;$19.20</div>
                      <a href="https://example.com/notebook" style="display:inline-block;border:2px solid #1f3a3d;color:#1f3a3d;
                         padding:7px 16px;border-radius:5px;text-decoration:none;font-size:13px;font-weight:bold">Add to bag</a></td>
                    <td width="33%" align="center" valign="top" style="padding:0 8px">
                      <div style="height:130px;border-radius:8px;background:linear-gradient(150deg,#c8d3d6,#5d7b82)"></div>
                      <div style="font-weight:bold;margin-top:12px">Brass fountain pen</div>
                      <div style="color:#7a8487;font-size:13px;margin:4px 0 10px"><s>$58</s> &nbsp;$46.40</div>
                      <a href="https://example.com/pen" style="display:inline-block;border:2px solid #1f3a3d;color:#1f3a3d;
                         padding:7px 16px;border-radius:5px;text-decoration:none;font-size:13px;font-weight:bold">Add to bag</a></td>
                    <td width="33%" align="center" valign="top" style="padding:0 8px">
                      <div style="height:130px;border-radius:8px;background:linear-gradient(150deg,#efd9a7,#c99a3c)"></div>
                      <div style="font-weight:bold;margin-top:12px">Reading lamp</div>
                      <div style="color:#7a8487;font-size:13px;margin:4px 0 10px"><s>$120</s> &nbsp;$96.00</div>
                      <a href="https://example.com/lamp" style="display:inline-block;border:2px solid #1f3a3d;color:#1f3a3d;
                         padding:7px 16px;border-radius:5px;text-decoration:none;font-size:13px;font-weight:bold">Add to bag</a></td>
                  </tr></table></td></tr>
                <tr><td style="padding:24px 30px">
                  <table width="100%" cellpadding="10" cellspacing="0" style="font-size:13px;border-collapse:collapse">
                    <tr bgcolor="#f5f1ea"><th align="left">Category</th><th align="left">Offer</th><th align="right">Ends</th></tr>
                    <tr><td style="border-bottom:1px solid #eee">Notebooks &amp; paper</td><td style="border-bottom:1px solid #eee">20% off</td><td align="right" style="border-bottom:1px solid #eee">Sunday</td></tr>
                    <tr><td style="border-bottom:1px solid #eee">Pens &amp; ink</td><td style="border-bottom:1px solid #eee">20% off</td><td align="right" style="border-bottom:1px solid #eee">Sunday</td></tr>
                    <tr><td>Lighting</td><td>20% off + free bulb</td><td align="right">While stocks last</td></tr>
                  </table></td></tr>
                <tr><td align="center" style="padding:6px 30px 28px;font-size:11px;color:#9aa3a5;line-height:17px">
                  Fernwood Supply Co. &middot; 14 Alder Lane<br>
                  <a href="https://example.com/unsubscribe" style="color:#9aa3a5">Unsubscribe</a></td></tr>
              </table></td></tr></table>
            </body></html>
            """, unsubscribe: list("<mailto:unsubscribe@example.com?subject=Unsubscribe%20me>", oneClick: false)),
        ],
        "demo-17": [
            Line(from: "Ada Quill", to: "me", hoursBefore: 0, body: """
            Notes from the Orchard, no. 18. On keeping a commonplace book.
            """, html: """
            <html><body>
              <h1>On keeping a commonplace book</h1>
              <p><em>Notes from the Orchard, no. 18</em></p>
              <p>For about three years now I have carried a small notebook whose only job is to hold other people&rsquo;s
              sentences. Not my thoughts about them, just the sentences, copied out by hand with the page number and a date.</p>
              <p>It started as a way to slow down. Copying a line takes perhaps thirty seconds, and in those thirty seconds you
              notice things you skimmed past the first time: where the comma falls, which word was chosen over a plainer one,
              how the sentence turns at the end.</p>
              <blockquote>The notebook is not a record of what I read. It is a record of what stopped me.</blockquote>
              <p>A few things I have learned along the way:</p>
              <ol>
                <li>Paper matters less than you think. A cheap notebook you carry beats a beautiful one you don&rsquo;t.</li>
                <li>Index it. A single line at the back, &ldquo;margins, p. 14&rdquo;, is the difference between a diary and a tool.</li>
                <li>Reread it in winter. The best entries are the ones you have forgotten writing.</li>
              </ol>
              <p>Next week: the orchard in its bare months, and a reader&rsquo;s question about reading aloud.</p>
              <p>Warmly,<br>Ada</p>
              <p><a href="https://example.com/orchard/18">Read this on the web</a> &middot;
              <a href="https://example.com/orchard/unsubscribe">Unsubscribe</a></p>
            </body></html>
            """, unsubscribe: list("<https://example.com/orchard/one-click/18>", oneClick: true)),
        ],
    ]

    private static let baseScripts: [String: [Line]] = [
        "demo-1": [
            Line(from: "Mara Ellison", to: "me", hoursBefore: 30, body: """
            Hi love,

            Are you around on Sunday? Dad keeps asking when we're all going to sit at the same table again, and I think he's right that it's been too long.

            No pressure if the week is already full. I just wanted to ask before it gets away from us.
            """),
            Line(from: "me", to: "Mara Ellison", hoursBefore: 26, body: """
            Sunday works. I can be there by five, maybe a little earlier if the trains behave.

            Can I bring anything? I'm happy to make the bread again, or pick up something sweet from the bakery on the corner.
            """),
            Line(from: "Mara Ellison", to: "me", hoursBefore: 0, body: """
            We're thinking of doing something simple this week. Soup, bread, and a long walk after if the weather holds.

            Bread would be perfect. The rye from last time is still being talked about, so no pressure at all.

            Five is lovely. Come hungry, and bring a warm coat in case we make it down to the river.
            """),
        ],
        "demo-2": [
            Line(from: "Theo Park", to: "me", hoursBefore: 20, body: """
            Here's a first pass at the homepage copy. I leaned on the line about reading slowly, since that seemed to land in the workshop.

            It's long right now. I'd rather cut from something too full than pad something too thin.
            """),
            Line(from: "Theo Park", to: "me", hoursBefore: 0, body: """
            I tightened the opening and cut the third section entirely. Let me know if it reads too quiet now.

            The headline is down to six words. The paragraph under it does the explaining, so the headline doesn't have to.

            If it feels right, I'll send it over to Lena for layout tomorrow morning.
            """),
        ],
        "demo-3": [
            Line(from: "Juniper Books", to: "me", hoursBefore: 0, body: """
            The Elements of Typographic Style is on its way and should arrive by Thursday.

            We wrapped it in brown paper, as we do with every order, and tucked a bookmark inside the front cover.

            Thank you for buying from a small shop. It means more than we can say in a shipping note.
            """),
        ],
        "demo-4": [
            Line(from: "Ana Ruiz", to: "me", hoursBefore: 52, body: """
            Could we find an hour on Thursday morning to talk about Q1? I'd like to go in with a short list rather than a long one.

            Bring anything you think we should stop doing. That list matters as much as the other one.
            """),
            Line(from: "me", to: "Ana Ruiz", hoursBefore: 48, body: """
            Thursday at nine works for me.

            I have a few things for the stop list already. Most of them are projects we kept alive out of habit more than conviction.
            """),
            Line(from: "Ana Ruiz", to: "me", hoursBefore: 26, body: """
            I've booked the small room upstairs, the one with the good light.

            Let's keep it to the two of us for the first half hour, then bring Theo in once we have a shape.
            """),
            Line(from: "Ana Ruiz", to: "me", cc: "Theo Park, Lena Fischer", hoursBefore: 0, body: """
            Attached the notes from this morning. The short version: fewer projects, more time on each.

            We landed on three things for the quarter. Everything else moves to a "later" list, which we'll look at again in April.

            Thank you for pushing on the stop list. It was the most useful part of the hour.

            Ana
            """),
        ],
        "demo-5": [
            Line(from: "Sam Okafor", to: "me", hoursBefore: 120, body: """
            Are we still thinking about Lisbon in March? I keep looking at the flights and then closing the tab.

            I'd love to go before it gets warm and crowded. Somewhere we can walk everywhere and eat late.
            """),
            Line(from: "me", to: "Sam Okafor", hoursBefore: 100, body: """
            Yes, very much still thinking about it.

            March is good for me, mostly. The first week is busy, but anything after that I can move around.
            """),
            Line(from: "Sam Okafor", to: "me", hoursBefore: 74, body: """
            Perfect. I'll start looking at places to stay.

            Hotel or flat? I lean toward a flat, mostly so we can buy too much bread at the market and have somewhere to put it.
            """),
            Line(from: "me", to: "Sam Okafor", hoursBefore: 50, body: """
            Flat, definitely. Bonus points for a window that opens onto something other than a wall.

            And somewhere quiet enough to read in the afternoon.
            """),
            Line(from: "Sam Okafor", to: "me", hoursBefore: 0, body: """
            Found a small flat near Alfama with a terrace. Are the second and third weeks still open for you?

            It's up a steep hill, which I'm choosing to see as a feature. The photos show a table outside and a lemon tree in a pot.

            If you say yes, I'll book it tonight before someone else does.
            """),
        ],
        "demo-6": [
            Line(from: "Studio Billing", to: "me", hoursBefore: 0, body: """
            Your invoice for February is ready. Payment is due within thirty days.

            Invoice 2026-114 covers design work through the end of the month. A PDF copy is attached for your records.

            If anything looks off, reply to this message and we'll sort it out.
            """),
        ],
        "demo-7": [
            Line(from: "me", to: "Rowan Hale", hoursBefore: 72, body: """
            Sending you that article I mentioned, the one about margins and why we stopped noticing them.

            It's long, but it's the kind of long that earns it. Read it on paper if you can.
            """),
            Line(from: "Rowan Hale", to: "me", hoursBefore: 0, body: """
            I finally read it. You were right about the part on margins; I keep noticing them everywhere now.

            Menus, train timetables, the back of the cereal box. Most things are crowded right up to the edge, as if empty space were a waste.

            Thank you for sending it. Let me know what you're reading next.
            """),
        ],
        "demo-8": [
            Line(from: "me", to: "Lena Fischer", hoursBefore: 40, body: """
            Hi Lena,

            Could you send over specimens for the serif we talked about last week? I'd like to see it at body sizes before we commit.
            """),
            Line(from: "Lena Fischer", to: "me", hoursBefore: 28, body: """
            Of course. I'm printing a few pages so you can see it on paper, not just on screen.

            I'll send PDFs too, in case you'd rather print them yourself.
            """),
            Line(from: "Lena Fischer", to: "me", hoursBefore: 0, body: """
            Sending over the specimens for the serif we discussed. The italic is lovely at text sizes.

            I set the same paragraph at 15, 17 and 19 points so you can compare. The 17 feels right to me, with a little more leading than you'd expect.

            Let me know what you think once you've had them on your desk for a day or two.

            Lena
            """),
        ],
        "demo-9": [
            Line(from: "Neighborhood Garden", to: "me", hoursBefore: 0, body: """
            Join us on the first Saturday of April. Bring gloves; we'll have seedlings and coffee.

            This year we're planting beans along the north fence and herbs in the raised beds by the gate.

            Everyone is welcome, whether you've gardened for years or never held a trowel.
            """),
        ],
        "demo-10": [
            Line(from: "me", to: "me", hoursBefore: 0, body: """
            Books to find, a recipe to try, and the name of that song from the café.

            Books: something by Ursula Le Guin I haven't read yet, and the essay collection Rowan keeps mentioning.

            Recipe: the white bean soup with rosemary. Song: ask the barista on Tuesday.
            """),
        ],
        "demo-11": [
            Line(from: "Theo Park", to: "me", hoursBefore: 22, body: """
            Revised homepage copy is in the shared doc. I moved the quote higher and softened the closing line.

            Curious whether the new order reads more naturally to you.
            """),
            Line(from: "me", to: "Theo Park", hoursBefore: 0, body: """
            Thanks, Theo. This is close. One more pass on the closing line and I think we're there.

            The quote works much better near the top. It sets the tone before anything asks for attention.
            """),
        ],
        "demo-12": [
            Line(from: "Harbor Airlines", to: "me", hoursBefore: 0, body: """
            Your booking is confirmed. Check-in opens twenty-four hours before departure.

            You'll find your itinerary and seat assignment in the attached confirmation.

            We look forward to welcoming you on board.
            """),
        ],
    ]
}

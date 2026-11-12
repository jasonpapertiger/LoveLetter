import Foundation

/// Bodies for the demo threads seeded in `DemoData`. One script per thread id, oldest message first.
extension DemoData {
    private struct Line {
        let from: String
        let to: String
        /// How long before the thread's last message this one was sent.
        let hoursBefore: Double
        let body: String
        var html: String? = nil
        var unread = false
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
                          isUnread: line.unread)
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

    private static let scripts: [String: [Line]] = baseScripts.merging(htmlScripts) { a, _ in a }.merging(longScripts) { a, _ in a }

    /// A long conversation (12 messages, three people, one unread in the middle) for the conversation view.
    private static let longScripts: [String: [Line]] = [
        "demo-15": [
            Line(from: "Mara Ellison", to: "Rowan Hale, me", hoursBefore: 300, body: """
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
              body { font-family: Helvetica, Arial, sans-serif; background: #ffffff; color: #222; }
              .wrap { max-width: 600px; margin: 0 auto; }
              h1 { font-size: 30px; color: #b03a2e; }
              .cta { background: #b03a2e; color: #fff; padding: 12px 18px; border-radius: 4px; text-decoration: none; }
            </style></head>
            <body><div class="wrap">
              <p style="font-size:12px;color:#888">Issue 42 &middot; <a href="https://example.com/archive">Read online</a></p>
              <h1>On margins</h1>
              <p><img src="https://images.unsplash.com/photo-1512820790803-83ca734da794?w=1200" alt="An open book on a table" width="600"></p>
              <p>Why the empty space around a page is doing more work than you think. Margins give the eye somewhere to rest,
              a place for the thumb to hold the book, and a quiet frame that tells you where reading begins.</p>
              <h2>Three things to notice this week</h2>
              <ul>
                <li>How far the text sits from the edge of your phone screen.</li>
                <li>Whether the bottom margin is larger than the top. In good books it usually is.</li>
                <li>What happens to a paragraph when you give it twice the room.</li>
              </ul>
              <p>Robert Bringhurst wrote that the margin is part of the page, not what is left over. We tend to agree.
              <a href="https://example.com/margins">Read the full essay</a>.</p>
              <p><a class="cta" href="https://example.com/subscribe">Share The Slow Reader</a></p>
              <script>alert("tracking")</script>
              <img src="https://tracker.example.com/open.gif" width="1" height="1" onload="track()">
              <p style="font-size:11px;color:#999">You are receiving this because you subscribed. <a href="https://example.com/unsubscribe">Unsubscribe</a>.</p>
            </div></body></html>
            """),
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
            Line(from: "Ana Ruiz", to: "me", hoursBefore: 0, body: """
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

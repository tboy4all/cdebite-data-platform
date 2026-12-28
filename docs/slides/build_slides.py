"""Builds the management presentation as a real, editable PowerPoint file.

Run from the project root:
    uv run --no-project --with python-pptx python docs/slides/build_slides.py
"""

import re
from pathlib import Path

from pptx import Presentation
from pptx.chart.data import CategoryChartData
from pptx.dml.color import MSO_THEME_COLOR as TC
from pptx.enum.chart import (
    XL_CHART_TYPE,
    XL_LABEL_POSITION,
    XL_LEGEND_POSITION,
    XL_TICK_LABEL_POSITION,
    XL_TICK_MARK,
)
from pptx.enum.shapes import MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.opc.constants import RELATIONSHIP_TYPE as RT
from pptx.oxml import parse_xml
from pptx.util import Inches, Pt

# Every payment in the source is in EUR.
CURRENCY = "€"
PRESENTER = "Taiye Suleiman"
OUTPUT = Path(__file__).with_name("CDEBite_presentation.pptx")

# ---------- Look ----------
# One place for every colour. In PowerPoint: Design > Variants > Colors changes them all.
THEME = {
    "dk1": "1E2B27",
    "lt1": "FFFFFF",
    "dk2": "12372A",
    "lt2": "EEF4F0",
    "accent1": "1F6F50",
    "accent2": "F26B1D",
    "accent3": "9DB8AC",
    "accent4": "56665F",
}
INK, WHITE = TC.TEXT_1, TC.BACKGROUND_1
DEEP, SOFT = TC.TEXT_2, TC.BACKGROUND_2
GREEN, ORANGE, SAGE, GREY = TC.ACCENT_1, TC.ACCENT_2, TC.ACCENT_3, TC.ACCENT_4

LEFT = 0.7  # page margin, in inches
A_NS = "http://schemas.openxmlformats.org/drawingml/2006/main"


def money(value: float, decimals: int = 0) -> str:
    sign = "−" if value < 0 else ""
    return f"{sign}{CURRENCY}{abs(value):,.{decimals}f}"


prs = Presentation()
prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)

theme_part = prs.slide_master.part.part_related_by(RT.THEME)
theme_xml = theme_part.blob.decode("utf-8")
for name, value in THEME.items():
    theme_xml = re.sub(
        rf"<a:{name}>.*?</a:{name}>",
        f'<a:{name}><a:srgbClr val="{value}"/></a:{name}>',
        theme_xml,
        flags=re.DOTALL,
    )
theme_part._blob = theme_xml.encode("utf-8")

LAYOUT = prs.slide_layouts[5]  # "Title Only"
layout_title = LAYOUT.placeholders[0]
layout_title.left, layout_title.top = Inches(LEFT), Inches(0.5)
layout_title.width, layout_title.height = Inches(11.93), Inches(1.15)


# ---------- Building blocks ----------
def write(frame, paragraphs, align=PP_ALIGN.LEFT, gap=4):
    """paragraphs: list of (text, size, bold, colour)."""
    frame.word_wrap = True
    for i, (content, size, bold, colour) in enumerate(paragraphs):
        par = frame.paragraphs[0] if i == 0 else frame.add_paragraph()
        par.alignment = align
        par.space_after = Pt(gap)
        run = par.add_run()
        run.text = content
        run.font.size, run.font.bold = Pt(size), bold
        run.font.color.theme_color = colour


def text(slide, x, y, w, h, paragraphs, align=PP_ALIGN.LEFT, anchor=MSO_ANCHOR.TOP, gap=4):
    box = slide.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
    frame = box.text_frame
    frame.margin_left = frame.margin_right = frame.margin_top = frame.margin_bottom = 0
    frame.vertical_anchor = anchor
    write(frame, paragraphs, align, gap)
    return box


def shape(slide, kind, x, y, w, h, colour):
    item = slide.shapes.add_shape(kind, Inches(x), Inches(y), Inches(w), Inches(h))
    item.fill.solid()
    item.fill.fore_color.theme_color = colour
    item.line.fill.background()
    item.shadow.inherit = False
    return item


def card(slide, x, y, w, h, paragraphs, colour=SOFT, gap=4, top=False):
    """top=True starts the text at the top, so headings line up across a row of cards."""
    item = shape(slide, MSO_SHAPE.ROUNDED_RECTANGLE, x, y, w, h, colour)
    item.adjustments[0] = 0.07
    frame = item.text_frame
    frame.margin_left = frame.margin_right = Inches(0.25)
    frame.margin_top = frame.margin_bottom = Inches(0.3 if top else 0.12)
    frame.vertical_anchor = MSO_ANCHOR.TOP if top else MSO_ANCHOR.MIDDLE
    write(frame, paragraphs, gap=gap)
    return item


def number(slide, x, y, value):
    item = shape(slide, MSO_SHAPE.OVAL, x, y, 0.52, 0.52, GREEN)
    frame = item.text_frame
    frame.margin_left = frame.margin_right = frame.margin_top = frame.margin_bottom = 0
    frame.vertical_anchor = MSO_ANCHOR.MIDDLE
    write(frame, [(str(value), 18, True, WHITE)], PP_ALIGN.CENTER, gap=0)


def new_slide(title, notes, dark=False):
    slide = prs.slides.add_slide(LAYOUT)
    if dark:
        slide.background.fill.solid()
        slide.background.fill.fore_color.theme_color = DEEP
    frame = slide.shapes.title.text_frame
    frame.margin_left = frame.margin_right = frame.margin_top = frame.margin_bottom = 0
    frame.vertical_anchor = MSO_ANCHOR.TOP
    write(frame, [(title, 34, True, WHITE if dark else DEEP)], gap=0)
    slide.notes_slide.notes_text_frame.text = notes
    if not dark:
        box = text(slide, 11.83, 6.95, 0.8, 0.25, [], PP_ALIGN.RIGHT)
        par = box.text_frame.paragraphs[0]
        par.alignment = PP_ALIGN.RIGHT
        par._p.append(
            parse_xml(
                f'<a:fld xmlns:a="{A_NS}" id="{{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}}" '
                'type="slidenum"><a:rPr lang="en-GB" sz="1100"/>'
                f"<a:t>{len(prs.slides)}</a:t></a:fld>"
            )
        )
    return slide


def points(slide, x, y, w, items, step=1.5):
    """Short explanations beside a chart: a bold line, then one plain sentence."""
    for i, (head, body) in enumerate(items):
        text(slide, x, y + i * step, w, step - 0.15, [(head, 19, True, INK), (body, 15, False, GREY)])


def footnote(slide, content):
    text(slide, LEFT, 6.93, 10.8, 0.3, [(content, 11, False, GREY)])


def add_chart(slide, kind, x, y, w, h, categories, series, fmt, description):
    data = CategoryChartData(number_format=fmt)
    data.categories = categories
    for label, values in series:
        data.add_series(label, values)
    holder = slide.shapes.add_chart(kind, Inches(x), Inches(y), Inches(w), Inches(h), data)
    holder._element.xpath(".//p:cNvPr")[0].set("descr", description)
    chart = holder.chart
    chart.has_title = False
    chart.has_legend = len(series) > 1
    chart.font.size = Pt(14)
    chart.font.color.theme_color = INK
    chart.value_axis.visible = False
    chart.value_axis.has_major_gridlines = False
    chart.category_axis.major_tick_mark = XL_TICK_MARK.NONE
    chart.category_axis.tick_label_position = XL_TICK_LABEL_POSITION.LOW
    chart.category_axis.format.line.color.theme_color = SAGE
    return chart


def one_series(chart, fmt, colours):
    plot = chart.plots[0]
    plot.gap_width = 55
    plot.has_data_labels = True
    labels = plot.data_labels
    labels.show_value = True
    labels.number_format, labels.number_format_is_linked = fmt, False
    labels.position = XL_LABEL_POSITION.OUTSIDE_END
    labels.font.size, labels.font.bold = Pt(16), True
    labels.font.color.theme_color = INK
    series = plot.series[0]
    series.invert_if_negative = False
    for i, colour in enumerate(colours):
        fill = series.points[i].format.fill
        fill.solid()
        fill.fore_color.theme_color = colour


def stacked(chart, fmt, colours, label_colours):
    chart.legend.position = XL_LEGEND_POSITION.BOTTOM
    chart.legend.include_in_layout = False
    plot = chart.plots[0]
    plot.gap_width, plot.overlap = 45, 100
    for series, colour, label_colour in zip(plot.series, colours, label_colours, strict=True):
        series.format.fill.solid()
        series.format.fill.fore_color.theme_color = colour
        labels = series.data_labels
        labels.show_value = True
        labels.number_format, labels.number_format_is_linked = fmt, False
        labels.position = XL_LABEL_POSITION.CENTER
        labels.font.size, labels.font.bold = Pt(15), True
        labels.font.color.theme_color = label_colour


# ---------- 1. Title ----------
s = new_slide(
    "",
    "Good morning. I'm presenting the data platform I built for CDEBite, and what one month "
    "of data tells us about the business. I'll keep it in plain words, and I'm happy to take "
    "technical questions at the end.",
    dark=True,
)
s.shapes.title.top, s.shapes.title.height = Inches(1.9), Inches(1.7)
s.shapes.title.left, s.shapes.title.width = Inches(LEFT), Inches(8.2)
s.shapes.title.text_frame.paragraphs[0].runs[0].text = "One trusted view of CDEBite’s business"
s.shapes.title.text_frame.paragraphs[0].runs[0].font.size = Pt(48)
text(
    s, LEFT, 4.0, 7.6, 1.2,
    [
        ("October 2026: profit, delivery and promotions", 20, False, SAGE),
        (f"{PRESENTER}  |  December 2026", 16, False, SAGE),
    ],
    gap=12,
)  # fmt: skip
for i, (big, small) in enumerate(
    [("3", "sources joined"), ("15,500", "orders"), ("4", "cities in Portugal")]
):
    text(
        s, 9.5, 1.75 + i * 1.45, 3.2, 1.3,
        [(big, 44, True, ORANGE), (small, 16, False, WHITE)], gap=0,
    )  # fmt: skip

# ---------- 2. Problem ----------
s = new_slide(
    "Scattered data left four questions unanswered",
    "Orders and payments sat in a database. App clicks and courier locations sat in files. "
    "Shifts, promotions, contracts and refunds were typed into spreadsheets by hand. "
    "Because nothing was joined, nobody could answer these four questions with confidence.",
)
for i, (head, body) in enumerate(
    [
        ("Database", "Orders, payments, customers, restaurants, couriers"),
        ("App and GPS files", "What customers tap, where couriers are"),
        ("Four spreadsheets", "Shifts, promotions, contracts, refunds"),
    ]
):
    card(s, LEFT, 1.9 + i * 1.6, 4.5, 1.4, [(head, 20, True, DEEP), (body, 15, False, INK)])
for i, (head, body) in enumerate(
    [
        ("Do we make money on each order?", "Costs and income were in different places"),
        ("Why are deliveries late?", "Restaurant, road or too few couriers?"),
        ("Do promotions bring customers back?", "Or do people only use the discount?"),
        ("Can we trust the numbers?", "Manual sheets, repeated and missing records"),
    ]
):
    number(s, 6.0, 1.95 + i * 1.2, i + 1)
    text(
        s, 6.8, 1.93 + i * 1.2, 5.8, 1.05,
        [(head, 20, True, INK), (body, 15, False, GREY)], gap=2,
    )  # fmt: skip

# ---------- 3. Summary ----------
s = new_slide(
    "The average delivery loses money, and couriers are the main cost",
    "This is the whole talk on one page. The average delivered order loses about ten. "
    "One in six or seven deliveries is late. Promotions show no sign of bringing people back. "
    "And the numbers can be trusted, because they match the source exactly. "
    "If you remember one thing: start with courier shifts.",
)
for i, (big, head, body, colour) in enumerate(
    [
        (money(-10.07, 2), "per delivered order", "Couriers cost more than we earn", ORANGE),
        ("15.5%", "of deliveries are late", "They take more than 60 minutes", GREEN),
        ("84% vs 85%", "of customers return", "With a promotion vs without one", GREEN),
        ("100%", "of source rows loaded", "Totals match in all six database tables", GREEN),
    ]
):
    card(
        s, LEFT + (i % 2) * 6.07, 1.95 + (i // 2) * 1.95, 5.86, 1.75,
        [(big, 36, True, colour), (head, 18, True, INK), (body, 15, False, GREY)], gap=1,
    )  # fmt: skip
card(
    s, LEFT, 5.9, 11.93, 0.8,
    [("Where to start: match courier shifts to demand, beginning with Coimbra", 19, True, WHITE)],
    colour=DEEP,
)  # fmt: skip

# ---------- 4. Platform ----------
s = new_slide(
    "The platform joins all the data every day",
    "Think of a restaurant kitchen. Ingredients arrive, we store them untouched, we clean and "
    "prepare them, and we serve a finished dish. Airflow is the head chef: it starts each step "
    "in the right order and tells us on Slack if something goes wrong. "
    "For technical listeners: Python extracts to Parquet in S3, Snowflake loads it with COPY, "
    "and dbt builds staging, intermediate and mart layers.",
)
steps = [
    ("Collect", "Python", "Read one day from each source"),
    ("Store", "Amazon S3", "Keep an untouched copy"),
    ("Load", "Snowflake", "Bring it into one place"),
    ("Clean", "dbt", "Fix errors, apply business rules"),
    ("Answer", "Data tables", "Profit, delivery, promotions"),
]
for i, (head, tool, body) in enumerate(steps):
    x = LEFT + i * 2.45
    last = i == len(steps) - 1
    card(
        s, x, 2.1, 2.13, 2.5,
        [
            (head, 19, True, WHITE if last else DEEP),
            (tool, 15, True, SAGE if last else GREEN),
            (body, 15, False, WHITE if last else INK),
        ],
        colour=DEEP if last else SOFT, gap=8, top=True,
    )  # fmt: skip
    if not last:
        shape(s, MSO_SHAPE.CHEVRON, x + 2.19, 3.22, 0.2, 0.26, ORANGE)
card(
    s, LEFT, 4.95, 11.93, 1.35,
    [
        ("Airflow runs every step in order, once a day", 19, True, DEEP),
        ("It tries again after a short problem, and sends a Slack alert if a step still fails",
         15, False, INK),
    ],
)  # fmt: skip

# ---------- 5. Trust ----------
s = new_slide(
    "The numbers match the source, row for row",
    "Before showing any finding, I checked the totals. Every database table has exactly the "
    "same number of rows as the source. The build also runs 119 automatic data tests, and all "
    "pass. If a day arrives empty, the pipeline stops before it can replace good data.",
)
rows = [
    ("Table", "In the source", "In our platform"),
    ("Orders", "15,500", "15,500"),
    ("Order items", "38,754", "38,754"),
    ("Payments", "17,327", "17,327"),
    ("Customers", "2,000", "2,000"),
    ("Couriers", "150", "150"),
    ("Restaurants", "120", "120"),
]
table = s.shapes.add_table(
    len(rows), 3, Inches(LEFT), Inches(1.95), Inches(6.4), Inches(4.55)
).table
for r, row in enumerate(rows):
    for c, value in enumerate(row):
        cell = table.cell(r, c)
        cell.vertical_anchor = MSO_ANCHOR.MIDDLE
        write(
            cell.text_frame,
            [(value, 16, r == 0, WHITE if r == 0 else INK)],
            PP_ALIGN.LEFT if c == 0 else PP_ALIGN.RIGHT,
            gap=0,
        )
points(
    s, 7.8, 1.95, 4.83,
    [
        ("119 automatic tests, all passing", "They look for duplicates, gaps and odd values."),
        ("An empty day stops the pipeline", "Good data is never replaced by nothing."),
        ("Safe to run again", "Repeating a day gives the same result, with no duplicates."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 6. Profit ----------
s = new_slide(
    "Couriers cost more than we earn on an order",
    "We earn about 18 on a delivered order, from commission and the delivery fee. Couriers cost "
    "about 26. Discounts and refunds take almost 3 more. So we lose about 10. "
    "Even if we stopped every discount and refund, we would still lose money. "
    "Assumption to mention: courier pay per order is a city's shift pay for the day, shared "
    "across that day's delivered orders, plus the average bonus.",
)
text(s, LEFT, 1.85, 7.0, 0.35, [("Average per delivered order", 15, True, GREY)])
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_STACKED, LEFT, 2.2, 7.3, 3.45,
    ["We earn", "We spend"],
    [
        ("Commission and delivery fee", (18.39, None)),
        ("Couriers", (None, 25.68)),
        ("Discounts and refunds", (None, 2.78)),
    ],
    "0.00", "Per order we earn 18.39 and spend 28.46: couriers 25.68, discounts and refunds 2.78",
)  # fmt: skip
stacked(chart, f'"{CURRENCY}"0.00', [GREEN, ORANGE, SAGE], [WHITE, INK, INK])
chart.font.size = Pt(13)
card(
    s, LEFT, 5.8, 7.3, 0.9,
    [(f"We lose {money(10.07, 2)} on the average delivered order", 18, True, DEEP)],
)  # fmt: skip
points(
    s, 8.5, 2.1, 4.13,
    [
        (f"{money(-124888)} in one month", "Across 12,402 delivered orders."),
        ("Discounts are a small part",
         f"Without any discounts or refunds, we would still lose about {money(90000)}."),
        ("Two ways forward", "Fewer unused courier hours, or more income per order."),
    ],
)  # fmt: skip
footnote(s, "Courier cost: a city’s daily shift pay shared across its delivered orders, plus bonus")

# ---------- 7. Shifts ----------
s = new_slide(
    "Half of courier shifts have no matching delivery",
    "Fifty-three percent of planned shifts show no delivery by that courier in that time. "
    "Coimbra stands out at two thirds. Be careful with this number: the spreadsheet shows "
    "planned shifts, and couriers often deliver outside them. So this is the most we could be "
    "wasting, not the exact amount. The first step is to record the hours really worked.",
)
text(s, LEFT, 1.85, 7.0, 0.35, [("Shifts with no matching delivery", 15, True, GREY)])
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_CLUSTERED, LEFT, 2.2, 7.2, 4.5,
    ["Coimbra", "Lisbon", "Braga", "Porto"],
    [("Shifts", (584 / 881, 475 / 944, 428 / 863, 347 / 784))],
    "0%", "Shifts with no matching delivery: Coimbra 66%, Lisbon 50%, Braga 50%, Porto 44%",
)  # fmt: skip
one_series(chart, "0%", [ORANGE, SAGE, SAGE, SAGE])
chart.value_axis.minimum_scale, chart.value_axis.maximum_scale = 0, 0.8
points(
    s, 8.4, 2.1, 4.23,
    [
        (f"Up to {money(146544)} in pay", "That is 1,834 of 3,472 planned shifts."),
        ("Coimbra first", "Two in three shifts there have no matching delivery."),
        ("This is an upper limit", "Couriers also deliver outside their planned hours."),
    ],
)  # fmt: skip

# ---------- 8. Late deliveries ----------
s = new_slide(
    "Late orders wait longer and travel slower",
    "Late orders take 22 minutes longer. About half is lost on the road, and almost half between "
    "the start of cooking and pickup. Distance is not the reason: late trips are slightly "
    "shorter. We can't yet separate cooking from waiting for a courier, because the data has "
    "no 'food is ready' time. I also checked the hour of day and found no clear rush-hour "
    "pattern. Cancellations are similar for every cuisine, about 7 percent.",
)
text(s, LEFT, 1.85, 7.0, 0.35, [("Average minutes per order", 15, True, GREY)])
chart = add_chart(
    s, XL_CHART_TYPE.BAR_STACKED, LEFT, 2.2, 7.3, 3.4,
    ["Late", "On time"],
    [
        ("Before cooking", (5.5, 4.9)),
        ("Cooking and pickup", (26.4, 16.3)),
        ("On the road", (34.6, 23.2)),
    ],
    "0.0", "Late: 5.5, 26.4 and 34.6 minutes. On time: 4.9, 16.3 and 23.2 minutes",
)  # fmt: skip
stacked(chart, "0.0", [SAGE, ORANGE, GREEN], [INK, INK, WHITE])
card(
    s, LEFT, 5.8, 7.3, 0.9,
    [("Total: 66.5 minutes when late, 44.4 when on time", 18, True, DEEP)],
)  # fmt: skip
points(
    s, 8.5, 2.1, 4.13,
    [
        ("Not a distance problem", "Late trips are slightly shorter: 4.7 km against 4.9 km."),
        ("City and food type matter",
         "Porto is late most often (17.8%), Lisbon least (12.9%). Pizza 17.5%, sushi 11.8%."),
        ("No clear rush hour", "Lateness changes little through the day."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 9. Promotions ----------
s = new_slide(
    "No sign that promotions bring customers back",
    "I looked at each customer's first order in October and asked: did they order again within "
    "7 days? With a promotion 84 percent did, without one 85 percent. The small differences "
    "between codes can be chance. This compares groups, it isn't an experiment, so the next "
    "step is a proper test. Separately, the app gives every code the same discount, which is "
    "not what the marketing sheet says. We need to ask which one is right.",
)
text(
    s, LEFT, 1.85, 7.2, 0.35,
    [("Ordered again within 7 days, by code on first order", 15, True, GREY)],
)  # fmt: skip
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_CLUSTERED, LEFT, 2.2, 7.4, 4.5,
    ["No promo", "WEEKEND5", "VIP25", "SAVE20", "LUNCH10", "WELCOME15"],
    [("Returned", (0.849, 0.885, 0.833, 0.829, 0.822, 0.822))],
    "0%", "Returned within 7 days: no promo 85%, codes between 82% and 89%",
)  # fmt: skip
one_series(chart, "0%", [GREEN, SAGE, SAGE, SAGE, SAGE, SAGE])
chart.font.size = Pt(12)
chart.value_axis.minimum_scale, chart.value_axis.maximum_scale = 0, 1
points(
    s, 8.6, 2.1, 4.03,
    [
        (f"{money(26292)} given in discounts", "On 4,283 orders in October."),
        ("Every code works the same",
         f"The app gives 15%, up to {money(7, 2)}. The marketing sheet has different rules."),
        ("Rules are not checked", "1,965 orders got a discount outside the campaign rules."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 10. Paid orders ----------
s = new_slide(
    "1,927 paid orders have no recorded delivery",
    "These orders were paid, but their status never reached 'delivered'. They are spread over "
    "the whole month, so they are not just recent orders. The food may have arrived without the "
    "status being updated, or customers may have paid for nothing. We can't tell from the data, "
    "so someone needs to check a sample.",
)
text(s, LEFT, 1.85, 7.0, 0.35, [("Paid orders, by the last status recorded", 15, True, GREY)])
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_CLUSTERED, LEFT, 2.2, 7.2, 4.5,
    ["Order placed", "Being prepared", "Picked up"], [("Orders", (425, 715, 787))],
    "0", "Paid orders without delivery: placed 425, being prepared 715, picked up 787",
)  # fmt: skip
one_series(chart, "0", [SAGE, SAGE, ORANGE])
chart.value_axis.minimum_scale, chart.value_axis.maximum_scale = 0, 900
points(
    s, 8.4, 2.1, 4.23,
    [
        (f"About {money(151000)} paid", "Every one of these orders has a successful payment."),
        ("Two possible reasons", "The food never arrived, or nobody updated the status."),
        ("Check a sample now", "Call customers and couriers, and refund where needed."),
    ],
)  # fmt: skip

# ---------- 11. Platform next ----------
s = new_slide(
    "Three steps would make the platform stronger",
    "The platform works today, and I want to be open about its limits. It runs on one laptop, "
    "so if that is off, nothing runs and nobody is told. The app data only contains visits that "
    "ended in an order, so we can't yet see where customers give up. And we only have planned "
    "shifts, not the hours couriers really worked.",
)
for i, (head, now, then) in enumerate(
    [
        ("Always on", "It runs on one laptop, so if that is off, nothing runs.",
         "Move it to a server, with an outside monitor."),
        ("See lost customers", "App data only shows visits that ended in an order.",
         "Record every visit, so we see where people leave."),
        ("Real courier hours", "We only have planned shifts, not hours really worked.",
         "Record when couriers start and stop work."),
    ]
):  # fmt: skip
    card(
        s, LEFT + i * 4.08, 1.95, 3.77, 3.9,
        [
            (head, 21, True, DEEP),
            ("Today", 15, True, GREY),
            (now, 16, False, INK),
            ("Next", 15, True, GREEN),
            (then, 16, False, INK),
        ],
        gap=8, top=True,
    )  # fmt: skip

# ---------- 12. Recommendations ----------
s = new_slide(
    "Four decisions we need from you",
    "I'd like to leave with an owner for each of these. The first has the most effect on profit. "
    "The second matters most for customers, and it can start this week. Thank you. "
    "I'm happy to take questions.",
    dark=True,
)
for i, (head, body) in enumerate(
    [
        ("Match courier shifts to demand", "Start in Coimbra. Record real hours, then plan shifts."),
        ("Check the 1,927 paid orders", "Review a sample this week and refund where needed."),
        ("Agree one set of promotion rules", "Then test if each code brings extra orders."),
        ("Cut pickup and road time", "Start in Porto and with the slowest restaurants."),
    ]
):
    y = 1.85 + i * 1.25
    number(s, LEFT, y + 0.05, i + 1)
    text(
        s, LEFT + 0.85, y, 11.0, 1.1,
        [(head, 23, True, WHITE), (body, 17, False, SAGE)], gap=2,
    )  # fmt: skip

# ---------- 13. Appendix ----------
s = new_slide(
    "Appendix: our technical choices",
    "Backup slide for technical questions. Don't present it unless someone asks.",
)
rows = [
    ("Part", "Choice", "Why"),
    ("Infrastructure", "Terraform, state in S3", "Everything is code and can be recreated"),
    ("Raw data", "Parquet in S3, one file per day", "Rebuild the warehouse without the source"),
    ("Warehouse", "Snowflake, smallest size", "Pauses after 60 seconds without use"),
    ("Models", "dbt: 29 models, 119 tests", "Business rules are tested and reviewed"),
    ("Schedule", "Airflow: retries, backfill, alerts", "43 daily runs loaded in order"),
    ("Delivery", "Docker, GitHub Actions", "Every image is checked before publishing"),
    ("Secrets", "AWS Parameter Store", "No keys in the code or the image"),
]
table = s.shapes.add_table(
    len(rows), 3, Inches(LEFT), Inches(1.85), Inches(11.93), Inches(4.8)
).table
for c, width in enumerate((2.3, 4.6, 5.03)):
    table.columns[c].width = Inches(width)
for r, row in enumerate(rows):
    for c, value in enumerate(row):
        cell = table.cell(r, c)
        cell.vertical_anchor = MSO_ANCHOR.MIDDLE
        bold = r == 0 or c == 0
        write(cell.text_frame, [(value, 15, bold, WHITE if r == 0 else INK)], gap=0)

prs.save(OUTPUT)
print(f"Saved {OUTPUT} with {len(prs.slides)} slides")

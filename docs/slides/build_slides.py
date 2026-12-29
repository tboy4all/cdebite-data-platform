"""Builds the management presentation as a real, editable PowerPoint file.

Run from the project root:
    uv run --no-project --with python-pptx python docs/slides/build_slides.py

How to read this file: first the colours, then small helper functions that draw one
thing each (a card, a chart, a table), then the slides in order.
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
        lines = [(head, 19, True, INK), (body, 15, False, GREY)]
        text(slide, x, y + i * step, w, step - 0.15, lines)


def footnote(slide, content):
    text(slide, LEFT, 6.93, 10.8, 0.3, [(content, 11, False, GREY)])


def add_table(slide, rows, y, h, widths, size=15, numbers=False):
    """The first row is the header. numbers=True aligns every column after the first right."""
    table = slide.shapes.add_table(
        len(rows), len(widths), Inches(LEFT), Inches(y), Inches(sum(widths)), Inches(h)
    ).table
    for c, width in enumerate(widths):
        table.columns[c].width = Inches(width)
    for r, row in enumerate(rows):
        for c, value in enumerate(row):
            cell = table.cell(r, c)
            cell.vertical_anchor = MSO_ANCHOR.MIDDLE
            bold = r == 0 or c == 0
            align = PP_ALIGN.RIGHT if numbers and c > 0 else PP_ALIGN.LEFT
            colour = WHITE if r == 0 else INK
            write(cell.text_frame, [(value, size, bold, colour)], align, gap=0)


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
    "Good morning. I built a data platform for CDEBite. Today I will show what one month of "
    "data tells us about the business, and what I think we should do next. I will use plain "
    "words. Technical questions are welcome at the end.",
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
    "Leaders had four questions and no joined data",
    "The data was in three places. Orders and payments were in a database. App clicks and "
    "courier locations were in files. Shifts, promotions, contracts and refunds were in "
    "spreadsheets. To know the profit on one order, you need all three. "
    "So nobody could answer these four questions with confidence.",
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
        ("Do we make money on each order?", "Income and costs were in different places"),
        ("Why are deliveries late?", "Is it the restaurant or the road?"),
        ("Do promotions bring customers back?", "Or do people only use the discount?"),
        ("Can we trust the numbers?", "Some records were repeated or typed by hand"),
    ]
):
    number(s, 6.0, 1.95 + i * 1.2, i + 1)
    text(
        s, 6.8, 1.93 + i * 1.2, 5.8, 1.05,
        [(head, 20, True, INK), (body, 15, False, GREY)], gap=2,
    )  # fmt: skip

# ---------- 3. Summary ----------
s = new_slide(
    "In short: the average delivery loses money",
    "This is the whole talk on one page. The average delivered order loses about ten euros. "
    "About 15 in every 100 deliveries are late. Promotions show no sign of bringing people "
    "back. The data is complete: it matches the source database exactly. "
    "If you remember one thing: start with courier shifts.",
)
for i, (big, head, body, colour) in enumerate(
    [
        (money(-10.07, 2), "per delivered order", "Couriers cost more than we earn", ORANGE),
        ("15.5%", "of deliveries are late", "They take more than 60 minutes", GREEN),
        ("84% vs 85%", "of customers order again", "With a promotion vs without one", GREEN),
        ("100%", "of database rows loaded", "Totals match in all six tables", GREEN),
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
    "A daily pipeline brings all the data together",
    "Think of a restaurant kitchen. Ingredients arrive. We keep them in the store room, clean "
    "and prepare them, and serve a finished dish. Airflow is the head chef: it starts each "
    "step in the right order, and sends a Slack message if a step fails. "
    "Why keep a copy first? If something goes wrong later, we can start again from our copy. "
    "For technical listeners: Python writes Parquet to S3, Snowflake loads it with COPY, and "
    "dbt builds the staging, intermediate and mart layers.",
)
steps = [
    ("Collect", "Python", "Read one day from each source"),
    ("Store", "Amazon S3", "Keep our own copy"),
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
        ("Airflow runs every step in the right order", 19, True, DEEP),
        ("If a step fails, it tries again. If it still fails, we get a Slack message.",
         15, False, INK),
    ],
)  # fmt: skip

# ---------- 5. Cleaning ----------
s = new_slide(
    "We fix messy data before we use it",
    "Real data is never clean. The same order can arrive twice. People type promotion codes in "
    "different ways. Restaurant contracts change during the month. If we ignore this, we count "
    "money twice or use the wrong rate. Every fix is a written rule that we can check. "
    "I also checked all 2,000 customer emails, and they needed no correction.",
)
add_table(
    s,
    [
        ("What we found", "Example", "What we do"),
        ("Repeated records", "The same order read twice", "Keep the newest version"),
        ("Several payment tries", "One failed, then one worked", "Group them under one order"),
        ("Mixed promo codes", "save20 and SAVE20", "Use one spelling"),
        ("Badly typed order IDs", "A refund for #C2C3...", "Match it to the real order"),
        ("Shifts past midnight", "19:00 to 03:00", "Split the hours between two days"),
        ("Changing contracts", "A new rate from 17 October", "Use the rate of the order day"),
        ("Weak GPS points", "More than 50 metres off", "Leave them out"),
    ],
    y=1.85, h=4.8, widths=(3.4, 4.1, 4.43),
)  # fmt: skip

# ---------- 6. Trust ----------
s = new_slide(
    "Our totals match the source database exactly",
    "Before looking for answers, I checked that no data was missing. All six database tables "
    "have the same number of rows as the source. We also run 119 automatic tests, and they all "
    "pass. If important data arrives empty, the pipeline stops, so it can't replace good data.",
)
add_table(
    s,
    [
        ("Table", "In the source", "In our platform"),
        ("Orders", "15,500", "15,500"),
        ("Order items", "38,754", "38,754"),
        ("Payments", "17,327", "17,327"),
        ("Customers", "2,000", "2,000"),
        ("Couriers", "150", "150"),
        ("Restaurants", "120", "120"),
    ],
    y=1.95, h=4.55, widths=(2.2, 2.1, 2.1), size=16, numbers=True,
)  # fmt: skip
points(
    s, 7.8, 1.95, 4.83,
    [
        ("119 automatic tests, all passing", "They look for duplicates, gaps and odd values."),
        ("Empty data stops the pipeline", "Good data is never replaced by nothing."),
        ("Safe to run again", "Repeating a day does not count anything twice."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 7. Safety and release ----------
s = new_slide(
    "Protected, checked and easy to rebuild",
    "This slide is about how we look after the platform. Customer names, emails and phone "
    "numbers stay out of the reporting tables. Passwords and keys are in a secure store, not in "
    "the code. Each new version is checked automatically before it is published. And the cloud "
    "setup is written as code, so we can create it again. It is also cheap to run, because the "
    "data warehouse pauses when nobody uses it. For technical listeners: Terraform creates the "
    "infrastructure, secrets are in AWS Parameter Store, and GitHub Actions tests and publishes "
    "the Docker image.",
)
for i, (head, body) in enumerate(
    [
        ("Customer data is protected",
         "Names, emails and phone numbers stay out of the reporting tables."),
        ("Keys are kept safe", "They are in a secure store, never in the code."),
        ("New versions are checked", "A version that fails its checks is not published."),
        ("Easy to rebuild", "The cloud setup is code, and we keep our own copy of the raw data."),
    ]
):  # fmt: skip
    card(
        s, LEFT + (i % 2) * 6.07, 1.95 + (i // 2) * 2.35, 5.86, 2.15,
        [(head, 21, True, DEEP), (body, 16, False, INK)], gap=6,
    )  # fmt: skip

# ---------- 8. Profit ----------
s = new_slide(
    "We earn €18 on a delivery and spend €28",
    "On the average delivered order we earn about 18 euros, from commission and the delivery "
    "fee. Couriers cost about 26. Discounts and refunds cost almost 3 more. So we lose about "
    "10. If we stopped every discount and refund, we would still lose money. "
    "If someone asks how courier cost is calculated: we take a city's shift pay for the day, "
    "share it across that day's delivered orders, and add the average bonus. "
    "This is our assumption, and the business should confirm it.",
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
        ("Two ways forward", "Pay for fewer unused courier hours, or earn more per order."),
    ],
)  # fmt: skip
footnote(s, "Courier cost: a city’s daily shift pay shared across its delivered orders, plus bonus")

# ---------- 9. Shifts ----------
s = new_slide(
    "Half of planned shifts have no matching delivery",
    "In 53 percent of planned shifts, we find no delivery by that courier during those hours. "
    "In Coimbra it is two in three. Please be careful with this number. The spreadsheet shows "
    "the plan, and couriers often deliver outside it. So this is the most we could be wasting, "
    "not the exact amount. The first step is to record the hours couriers really work.",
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
        ("Start with Coimbra", "Two in three shifts there have no matching delivery."),
        ("This is an upper limit", "Couriers also deliver outside their planned hours."),
    ],
)  # fmt: skip

# ---------- 10. Late deliveries ----------
s = new_slide(
    "Late orders lose time at pickup and on the road",
    "Late orders take 22 minutes longer. About 11 of those minutes are on the road, and about "
    "10 are between the start of cooking and pickup. Distance is not the reason: late trips are "
    "slightly shorter. We can't yet say if the food is slow or the courier is slow to arrive, "
    "because the data has no 'food is ready' time. I also checked the hour of the day and found "
    "no clear rush hour.",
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
        ("Distance is not the reason", "Late trips are slightly shorter: 4.7 km, not 4.9 km."),
        ("City and food type matter",
         "Porto is late most often (17.8%), Lisbon least (12.9%). Pizza 17.5%, sushi 11.8%."),
        ("No clear rush hour", "No time of day stands out."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 11. Promotions ----------
s = new_slide(
    "No sign that promotions bring customers back",
    "I looked at each customer's first order in October. Did they order again within 7 days? "
    "With a promotion, 84 percent did. Without one, 85 percent did. The small differences "
    "between codes can be chance. This compares two groups. It is not an experiment, so the "
    "next step is a real test. I also found that the app gives every code the same discount: "
    "15 percent, up to 7 euros. The marketing sheet says SAVE20 and VIP25 should give a fixed "
    "5 euros. We need to agree which one is right.",
)
text(
    s, LEFT, 1.85, 7.2, 0.35,
    [("Ordered again within 7 days, by code on first order", 15, True, GREY)],
)  # fmt: skip
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_CLUSTERED, LEFT, 2.2, 7.4, 4.5,
    ["No promo", "WEEKEND5", "VIP25", "SAVE20", "LUNCH10", "WELCOME15"],
    [("Ordered again", (0.849, 0.885, 0.833, 0.829, 0.822, 0.822))],
    "0%", "Ordered again within 7 days: no promo 85%, codes between 82% and 89%",
)  # fmt: skip
one_series(chart, "0%", [GREEN, SAGE, SAGE, SAGE, SAGE, SAGE])
chart.font.size = Pt(12)
chart.value_axis.minimum_scale, chart.value_axis.maximum_scale = 0, 1
points(
    s, 8.6, 2.1, 4.03,
    [
        (f"{money(26292)} given in discounts", "On 4,283 orders in October."),
        ("App and marketing disagree",
         f"The app gives 15%, up to {money(7)}, on every code. Two should give {money(5)}."),
        ("Rules are not checked", "1,965 orders got a discount outside the campaign rules."),
    ],
    step=1.6,
)  # fmt: skip

# ---------- 12. Order outcomes ----------
s = new_slide(
    "One in five orders has no completed delivery",
    "This is what happened to all 15,500 orders. Eighty percent were delivered. About 7 percent "
    "were cancelled, and that is similar for every type of food. The order data I used has no "
    "cancellation reason, so I can't say why. The other 2,000 orders never reached "
    "'delivered' or 'cancelled'. The next slide looks at them.",
)
text(s, LEFT, 1.85, 7.0, 0.35, [("All orders, by result", 15, True, GREY)])
chart = add_chart(
    s, XL_CHART_TYPE.COLUMN_CLUSTERED, LEFT, 2.2, 7.2, 4.5,
    ["Delivered", "No recorded delivery", "Cancelled"], [("Orders", (12402, 2000, 1098))],
    "#,##0", "All orders: 12,402 delivered, 2,000 with no recorded delivery, 1,098 cancelled",
)  # fmt: skip
one_series(chart, "#,##0", [SAGE, ORANGE, SAGE])
chart.value_axis.minimum_scale, chart.value_axis.maximum_scale = 0, 14000
points(
    s, 8.4, 2.1, 4.23,
    [
        ("80% are delivered", "That is 12,402 of 15,500 orders."),
        ("7.1% are cancelled", "Between 6.5% and 8.4% for every type of food."),
        ("12.9% have no final status", "Customers paid, but we can't see a delivery."),
    ],
)  # fmt: skip

# ---------- 13. Paid orders ----------
s = new_slide(
    "1,927 paid orders have no recorded delivery",
    "Customers paid for these orders, but the status never became 'delivered'. They are spread "
    "over the whole month, so they are not just new orders still on the way. Maybe the food "
    "arrived and nobody updated the status. Maybe it never arrived. The data can't tell us, "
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
footnote(s, "Leaves out 73 orders from the last day, which may still have been on the way")

# ---------- 14. Platform next ----------
s = new_slide(
    "Three gaps to close next",
    "The platform works today, and I want to be open about its limits. It runs on one laptop, "
    "so if that is off, nothing runs and nobody is told. The app data has almost only visits "
    "that ended in an order, so we can't see where customers give up. And we have the planned "
    "shifts, not the hours couriers really worked.",
)
for i, (head, now, then) in enumerate(
    [
        ("Always on", "It runs on one laptop. If that is off, nothing runs.",
         "Move it to a server, with an outside monitor."),
        ("See lost customers", "Almost every visit in the data ended in an order.",
         "Record every visit, so we see where people leave."),
        ("Real courier hours", "We only have planned shifts, not hours really worked.",
         "Record when couriers start and stop work."),
    ]
):  # fmt: skip
    card(
        s, LEFT + i * 4.08, 1.95, 3.77, 3.4,
        [
            (head, 21, True, DEEP),
            ("Today", 15, True, GREY),
            (now, 16, False, INK),
            ("Next", 15, True, GREEN),
            (then, 16, False, INK),
        ],
        gap=8, top=True,
    )  # fmt: skip

# ---------- 15. Recommendations ----------
s = new_slide(
    "Four decisions we need from you",
    "I would like each of these to have an owner before we leave. The first can help profit the "
    "most. The second matters most to customers, and it can start this week. Thank you. "
    "I am happy to take questions.",
    dark=True,
)
for i, (head, body) in enumerate(
    [
        ("Match courier shifts to demand", "Start in Coimbra. Record real hours, then plan."),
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

# ---------- 16. Appendix: choices ----------
s = new_slide(
    "Appendix: what we chose, and why",
    "Backup slide for technical questions. Don't present it unless someone asks.",
)
add_table(
    s,
    [
        ("Part", "Choice", "Why"),
        ("Infrastructure", "Terraform, state in S3", "It is code, so we can create it again"),
        ("Raw data", "Parquet in S3, one file per day", "We can reload without the source"),
        ("Warehouse", "Snowflake, smallest size", "It pauses after 60 seconds without use"),
        ("Models", "dbt: 29 models, 119 tests", "Each business rule is visible and tested"),
        ("Schedule", "Airflow", "Retries, alerts and past days in one tool"),
        ("Packaging", "Docker, GitHub Actions", "Only an image that passes is published"),
        ("Secrets", "AWS Parameter Store", "No keys in the code or the image"),
    ],
    y=1.85, h=4.8, widths=(2.3, 4.6, 5.03),
)  # fmt: skip

# ---------- 17. Appendix: data model ----------
s = new_slide(
    "Appendix: the tables behind each answer",
    "Backup slide for technical questions. The fct tables hold things that happened, such as an "
    "order or a delivery. The dim tables describe them: the date, customer, restaurant and "
    "courier. The first column names one row of each table, so nothing is counted twice.",
)
add_table(
    s,
    [
        ("One row is", "Table", "Question"),
        ("An order", "fct_orders", "Do we make money?"),
        ("A delivered order", "fct_deliveries", "Why are deliveries late?"),
        ("A planned shift", "fct_courier_shifts", "Do shifts match deliveries?"),
        ("A promo order", "fct_promo_redemptions", "Are promotion rules followed?"),
        ("An app visit", "fct_sessions", "What do customers do in the app?"),
        ("A detail", "dim_date, dim_users, and 2 more", "Who, where and when?"),
    ],
    y=1.85, h=4.5, widths=(2.7, 4.5, 4.73),
)  # fmt: skip

# ---------- 18. Appendix: one order ----------
s = new_slide(
    "Appendix: how one order moves through the code",
    "Backup slide for technical questions. Follow one order from top to bottom. The day is "
    "part of the file name, so running a day again replaces the same file. The load deletes "
    "that file's old rows and copies the new ones in one transaction. An order can still "
    "appear in two daily files, so staging keeps only its newest version.",
)
add_table(
    s,
    [
        ("Step", "File", "What it does"),
        ("Start", "cdebite_pipeline.py", "Starts the run for one day"),
        ("Extract", "postgres.py", "Reads the orders that changed that day"),
        ("Store", "raw.py", "Saves one file per day in S3"),
        ("Load", "snowflake_loader.py", "Replaces that file’s rows in Snowflake"),
        ("Clean", "stg_postgres__orders.sql", "Keeps the newest version of each order"),
        ("Calculate", "int_orders__courier_cost.sql", "Shares courier pay across deliveries"),
        ("Answer", "fct_orders.sql", "Gives the margin of each order"),
    ],
    y=1.85, h=4.8, widths=(2.3, 4.6, 5.03),
)  # fmt: skip

prs.save(OUTPUT)
print(f"Saved {OUTPUT} with {len(prs.slides)} slides")

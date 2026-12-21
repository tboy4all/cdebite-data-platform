"""Full load of the 4 static Google Sheets. Auth with a service account whose key is
read from SSM; the key never touches disk."""

import gspread
import pyarrow as pa
from google.oauth2.service_account import Credentials

# Read-only scope: even if the key leaked, it couldn't edit the sheets.
SCOPES = ["https://www.googleapis.com/auth/spreadsheets.readonly"]

# Dataset name -> spreadsheet ID (the part of the URL between /d/ and /edit).
# Not secrets: an ID is useless without a credential the sheet is shared with.
# Note: the source sheet is named "restuarant_..." (typo). We use the correct
# spelling for our dataset and record the mapping in the README.
SHEETS = {
    "courier_shifts_incentives": "1-hevf400gy97dboXXuIrQlMe0AOPVVSqRdEKdRohHc8",
    "marketing_campaigns_promos": "1PUdE0kcRvWAUPMh5IHF4il6JRfCsb_7qSONJTK8EJzU",
    "restaurant_commission_contracts": "1su37gv92CiWT29QGG7kKeZ_qQsunrkD3R3HjNG7H1jg",
    "support_refunds_disputes": "1wIBes3wVQT26gWUSULGnLKJqkDb0dmkXHuofTh_xKJw",
}


def extract(sa_info: dict, name: str) -> pa.Table:
    creds = Credentials.from_service_account_info(sa_info, scopes=SCOPES)
    worksheet = gspread.authorize(creds).open_by_key(SHEETS[name]).sheet1
    rows = (
        worksheet.get_all_values()
    )  # list of rows, every cell a STRING; first row = header
    header, data = rows[0], rows[1:]
    # Keep every value as text in raw. Typing and cleaning (e.g. '#ORD...' ids,
    # 25 -> 0.25, mixed-case promo codes) happens in dbt staging, where it's tested and visible.
    return pa.table(
        {
            col: [row[i] if i < len(row) else None for row in data]
            for i, col in enumerate(header)
        }
    )

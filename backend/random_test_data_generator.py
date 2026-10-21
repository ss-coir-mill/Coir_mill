import random
from datetime import datetime, date

class PythonRandomTestDataGenerator:
    """
    Deterministic random test data generator for backend FastAPI & SQLAlchemy tests.
    """
    def __init__(self, seed: int = 42):
        self.seed = seed
        self.rand = random.Random(seed)

    TAMIL_CUSTOMERS = [
        "ஸ்ரீ குமரன் காயர் இண்டஸ்ட்ரீஸ்",
        "பொள்ளாச்சி கொக்கோ நட்ஸ் டிரேடர்ஸ்",
        "வெங்கடேஸ்வரா ஃபைபர் மில்",
        "முருகன் எண்டர்பிரைசஸ்",
    ]

    ENGLISH_CUSTOMERS = [
        "Global Agri Imports Pvt Ltd",
        "Apex Coir Fiber Corp",
        "Southern Eco Substrates LLC",
        "Kongu Valley Fiber Traders",
        "O'Connor & Sons Exporters",
    ]

    PRODUCTS = [
        "தேங்காய் மட்டை (Raw Husk)",
        "பழுப்பு நார் (Brown Fiber)",
        "வெள்ளை நார் (White Fiber)",
        "காயர் பித் பிளாக் (Coir Pith Block 5kg)",
    ]

    ACCOUNTS = [
        "Petty Cash",
        "SBI Current A/c - 38291",
        "HDFC Factory A/c - 49102",
        "Cash Counter",
    ]

    def random_customer_name(self) -> str:
        return self.rand.choice(self.ENGLISH_CUSTOMERS)

    def random_tamil_string(self) -> str:
        return self.rand.choice(self.TAMIL_CUSTOMERS)

    def random_product_name(self) -> str:
        return self.rand.choice(self.PRODUCTS)

    def random_account_name(self) -> str:
        return self.rand.choice(self.ACCOUNTS)

    def random_gstin(self, state_code: str = "33") -> str:
        chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        pan = "".join(self.rand.choice(chars) for _ in range(5)) + \
              "".join(str(self.rand.randint(0, 9)) for _ in range(4)) + \
              self.rand.choice(chars)
        return f"{state_code}{pan}1Z{self.rand.choice(chars)}"

    def random_vehicle_number(self) -> str:
        districts = ["38", "39", "40", "41", "42"]
        dist = self.rand.choice(districts)
        chars = "ABCDEFGHJKLMNPQRSTUVWXYZ"
        s1 = self.rand.choice(chars)
        s2 = self.rand.choice(chars)
        num = self.rand.randint(1000, 9999)
        return f"TN {dist} {s1}{s2} {num}"

    def random_amount(self, min_val: float = 100.0, max_val: float = 50000.0) -> float:
        val = min_val + (self.rand.random() * (max_val - min_val))
        return round(val, 2)

    def random_date_str(self, year: int = 2026) -> str:
        month = self.rand.randint(1, 12)
        day = self.rand.randint(1, 28)
        return f"{year}-{month:02d}-{day:02d}"

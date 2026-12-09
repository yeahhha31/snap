from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

ExpenseCategory = Literal[
    "development",
    "programmers",
    "development_tools",
    "servers",
    "databases",
    "storage",
    "backups",
    "advertising",
    "promotion",
    "creators",
    "staff",
    "subscriptions",
    "app_store",
    "google_play",
    "legal",
    "accounting",
    "domain",
    "website",
    "equipment",
    "bank_fees",
    "custom",
]


class ExpenseClassification(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    expense_category: ExpenseCategory | None = None
    custom_category: str | None = Field(default=None, min_length=1, max_length=60)

    @model_validator(mode="after")
    def valid_category(self):
        if (self.expense_category == "custom") != (self.custom_category is not None):
            raise ValueError("A custom label belongs to a custom category")
        return self

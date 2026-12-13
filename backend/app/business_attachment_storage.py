import os
from contextlib import closing, contextmanager
from functools import lru_cache

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError
from fastapi import HTTPException


@lru_cache(maxsize=1)
def _client():
    # Initialize once, including boto3's credential-provider chain.
    return boto3.Session().client(
        "s3",
        endpoint_url=os.getenv("SNAP_ATTACHMENTS_S3_ENDPOINT") or None,
        region_name=os.getenv("AWS_DEFAULT_REGION", "us-east-1"),
        config=Config(
            connect_timeout=2,
            read_timeout=4,
            retries={"total_max_attempts": 1},
            s3={"addressing_style": "path"},
        ),
    )


@contextmanager
def _storage():
    bucket = os.getenv("SNAP_ATTACHMENTS_S3_BUCKET")
    if not bucket:
        raise HTTPException(503, "Attachment storage unavailable")
    try:
        yield _client(), bucket
    except BotoCoreError, ClientError, OSError:
        raise HTTPException(503, "Attachment storage unavailable") from None


def store_attachment(key: str, content_type: str, content: bytes) -> None:
    with _storage() as (client, bucket):
        client.put_object(
            Bucket=bucket, Key=key, ContentType=content_type, Body=content
        )


def read_attachment(key: str, size: int) -> bytes:
    with _storage() as (client, bucket):
        result = client.get_object(Bucket=bucket, Key=key)
        with closing(result["Body"]) as body:
            data = body.read(size + 1)
        if len(data) != size:
            raise HTTPException(503, "Attachment storage unavailable")
        return data


def delete_attachment(key: str) -> None:
    with _storage() as (client, bucket):
        client.delete_object(Bucket=bucket, Key=key)

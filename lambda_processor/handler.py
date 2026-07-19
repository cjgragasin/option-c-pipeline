import boto3
import json
import os
import base64
import urllib.request
from urllib.parse import unquote_plus

s3  = boto3.client("s3", region_name="ap-southeast-1")
sqs = boto3.client("sqs", region_name="ap-southeast-1")

GEMINI_API_KEY = os.environ["GEMINI_API_KEY"]
SQS_QUEUE_URL  = os.environ["SQS_QUEUE_URL"]
BUCKET_NAME    = os.environ["BUCKET_NAME"]


def process_with_gemini(bucket, filename):
    """Read PDF from S3 and send to Gemini to extract content"""
    response   = s3.get_object(Bucket=bucket, Key=filename)
    pdf_bytes  = response["Body"].read()
    pdf_base64 = base64.standard_b64encode(pdf_bytes).decode("utf-8")

    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent?key={GEMINI_API_KEY}"

    prompt = """Extract the following from this document and return JSON only, no markdown:
{
    "summary": "2-3 sentence summary",
    "key_topics": ["topic1", "topic2"],
    "full_text": "complete extracted text from the document"
}"""

    payload = json.dumps({
        "contents": [{
            "parts": [
                {"inline_data": {"mime_type": "application/pdf", "data": pdf_base64}},
                {"text": prompt}
            ]
        }]
    }).encode("utf-8")

    req = urllib.request.Request(
        url,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST"
    )

    with urllib.request.urlopen(req, timeout=120) as res:
        result = json.loads(res.read().decode("utf-8"))
        raw = result["candidates"][0]["content"]["parts"][0]["text"]
        raw = raw.replace("```json", "").replace("```", "").strip()
        return json.loads(raw)


def lambda_handler(event, context):
    for record in event["Records"]:
        bucket   = record["s3"]["bucket"]["name"]
        filename = unquote_plus(record["s3"]["object"]["key"])

        if not filename.lower().endswith(".pdf"):
            print(f"Skipping non-PDF: {filename}")
            continue

        print(f"Processing: {filename}")

        extracted = process_with_gemini(bucket, filename)
        print(f"Extracted {len(extracted.get('full_text', ''))} characters")

        message = {
            "filename":   filename,
            "bucket":     bucket,
            "summary":    extracted.get("summary", ""),
            "key_topics": extracted.get("key_topics", []),
            "full_text":  extracted.get("full_text", "")
        }

        sqs.send_message(
            QueueUrl    = SQS_QUEUE_URL,
            MessageBody = json.dumps(message)
        )

        print(f"Sent to SQS: {filename}")

    return {"statusCode": 200}
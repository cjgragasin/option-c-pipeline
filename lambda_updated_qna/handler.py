import boto3
import json
import os
import urllib.request
import base64
from boto3.dynamodb.conditions import Key

s3       = boto3.client("s3", region_name="ap-southeast-1")
dynamodb = boto3.resource("dynamodb", region_name="ap-southeast-1")
table    = dynamodb.Table(os.environ.get("DOCUMENTS_TABLE", "genai-documents"))

BUCKET_NAME    = os.environ.get("BUCKET_NAME", "cjgragasin.ai.project")
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")


def call_gemini(prompt_parts):
    url = f"https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent?key={GEMINI_API_KEY}"
    payload = json.dumps({"contents": [{"parts": prompt_parts}]}).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST"
    )
    with urllib.request.urlopen(req) as res:
        result = json.loads(res.read().decode("utf-8"))
        return result["candidates"][0]["content"]["parts"][0]["text"]


def get_indexed_document(filename):
    """Check DynamoDB for pre-indexed document content"""
    try:
        result = table.get_item(Key={"filename": filename})
        return result.get("Item")
    except Exception as e:
        print(f"DynamoDB lookup failed: {e}")
        return None


def lambda_handler(event, context):
    if event.get("httpMethod") == "OPTIONS":
        return {
            "statusCode": 200,
            "headers": {
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Headers": "content-type",
                "Access-Control-Allow-Methods": "POST, OPTIONS"
            },
            "body": ""
        }

    try:
        body     = json.loads(event.get("body", "{}"))
        question = body.get("question", "")
        filename = body.get("filename", "")

        if not question or not filename:
            return {
                "statusCode": 400,
                "headers": {"Access-Control-Allow-Origin": "*"},
                "body": json.dumps({"error": "Question and filename are required"})
            }

        # Try DynamoDB first (fast path — pre-indexed content)
        indexed = get_indexed_document(filename)

        if indexed:
            print(f"Using indexed content for: {filename}")
            # Send pre-extracted text to Gemini — much faster, no PDF re-read
            answer = call_gemini([
                {"text": f"Document summary: {indexed['summary']}\n\nFull document content:\n{indexed['full_text']}\n\nQuestion: {question}"}
            ])
        else:
            print(f"No index found, reading PDF from S3: {filename}")
            # Fallback — original behavior, read PDF directly
            response   = s3.get_object(Bucket=BUCKET_NAME, Key=filename)
            pdf_bytes  = response["Body"].read()
            pdf_base64 = base64.standard_b64encode(pdf_bytes).decode("utf-8")
            answer = call_gemini([
                {"inline_data": {"mime_type": "application/pdf", "data": pdf_base64}},
                {"text": question}
            ])

        return {
            "statusCode": 200,
            "headers": {"Access-Control-Allow-Origin": "*"},
            "body": json.dumps({"answer": answer})
        }

    except Exception as e:
        return {
            "statusCode": 500,
            "headers": {"Access-Control-Allow-Origin": "*"},
            "body": json.dumps({"error": str(e)})
        }

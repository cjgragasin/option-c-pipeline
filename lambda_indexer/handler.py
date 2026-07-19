import boto3
import json
import os
from datetime import datetime

dynamodb = boto3.resource("dynamodb", region_name="ap-southeast-1")
table    = dynamodb.Table(os.environ["TABLE_NAME"])


def lambda_handler(event, context):
    for record in event["Records"]:
        message = json.loads(record["body"])
        filename = message["filename"]

        print(f"Indexing: {filename}")

        # Store in DynamoDB
        table.put_item(Item={
            "filename":    filename,
            "bucket":      message["bucket"],
            "summary":     message["summary"],
            "key_topics":  message["key_topics"],
            "full_text":   message["full_text"],
            "indexed_at":  datetime.utcnow().isoformat(),
            "status":      "indexed"
        })

        print(f"Indexed: {filename}")

    return {"statusCode": 200}

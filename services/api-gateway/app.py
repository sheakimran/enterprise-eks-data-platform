from platform_common import create_app

app = create_app("api-gateway", ["health","routes"])


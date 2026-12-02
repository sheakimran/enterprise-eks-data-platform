from platform_common import create_app

app = create_app("auth-service", ["login","token"])


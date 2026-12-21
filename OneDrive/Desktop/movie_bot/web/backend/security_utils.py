"""TLS defaults shared by outbound HTTP clients."""
import ssl


def sslctx() -> ssl.SSLContext:
    """Return a context that verifies certificate chains and hostnames."""
    return ssl.create_default_context()

import ssl
import unittest

from security_utils import sslctx


class TlsDefaultsTests(unittest.TestCase):
    def test_outbound_tls_verifies_certificates_and_hostnames(self):
        context = sslctx()
        self.assertEqual(context.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(context.check_hostname)


if __name__ == "__main__":
    unittest.main()

import os
import tempfile
import unittest

import requests

from fastweather.services import errors
from fastweather.services.errors import PlainError, plain

NWS = "https://api.weather.gov/alerts/active?point=43.07,-89.38"


def failed(cls, url=NWS, status=None, text="HTTPSConnectionPool(host='x', port=443): Max retries exceeded"):
    request = requests.Request("GET", url).prepare()
    response = None
    if status:
        response = requests.Response()
        response.status_code = status
        response.url = url
    return cls(text, request=request, response=response)


class PlainTests(unittest.TestCase):
    def test_network_failures_name_the_service_and_say_what_to_do(self):
        cases = [
            (failed(requests.ConnectionError),
             "Can't reach the National Weather Service. Check your internet connection."),
            (failed(requests.ConnectTimeout),
             "Can't reach the National Weather Service. Check your internet connection."),
            (failed(requests.ReadTimeout),
             "The National Weather Service took too long to answer. Try again in a few minutes."),
            (failed(requests.HTTPError, status=503),
             "The National Weather Service answered with an error (503). Try again in a few minutes."),
            (failed(requests.HTTPError, "https://archive-api.open-meteo.com/v1/archive", 429),
             "Open-Meteo is busy. Try again in a few minutes."),
            (failed(requests.ConnectionError, "https://nominatim.openstreetmap.org/search?q=x"),
             "Can't reach the place search. Check your internet connection."),
            (requests.ConnectionError("no request"),
             "Can't reach the service. Check your internet connection."),
        ]
        for error, sentence in cases:
            with self.subTest(sentence=sentence):
                self.assertEqual(plain(error), sentence)

    def test_a_lookalike_host_is_not_named(self):
        self.assertIn("the service", plain(failed(requests.ConnectionError, "https://notgithub.com/x")))

    def test_our_own_sentences_are_kept(self):
        self.assertEqual(plain(PlainError("Nothing here.")), "Nothing here.")

    def test_never_empty_and_never_technical(self):
        for error in (KeyError("current"), ValueError(""), PlainError(""), Exception(),
                      failed(requests.ConnectionError), failed(requests.TooManyRedirects)):
            with self.subTest(error=repr(error)):
                text = plain(error)
                self.assertTrue(text.strip())
                for bad in ("HTTPSConnectionPool", "retries", "'current'", "http"):
                    self.assertNotIn(bad, text)

    def test_a_file_error_says_what_windows_said(self):
        self.assertEqual(plain(PermissionError(13, "Permission denied", "x.txt")), "Permission denied.")

    def test_details_go_to_the_log(self):
        with tempfile.TemporaryDirectory() as folder:
            errors.start_log(folder)
            handler = errors.log.handlers[-1]
            try:
                plain(failed(requests.ConnectionError))
            finally:
                handler.close()
                errors.log.removeHandler(handler)
            with open(os.path.join(folder, "errors.log"), encoding="utf-8") as f:
                self.assertIn("HTTPSConnectionPool", f.read())


if __name__ == "__main__":
    unittest.main()

import os
import socket
import tempfile
import unittest
from unittest import mock

import requests

from fastweather.services import alert_service, errors, http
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
            (failed(requests.HTTPError, status=404), "The National Weather Service refused the request (404)."),
            (failed(requests.exceptions.SSLError),
             "Couldn't make a secure connection to the National Weather Service. Check this computer's "
             "date and time, and whether the network needs you to sign in."),
            (socket.gaierror(11001, "getaddrinfo failed"),
             "Can't reach the service. Check your internet connection."),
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
                for bad in ("HTTPSConnectionPool", "retries", "'current'", "http", "KeyError", "ValueError"):
                    self.assertNotIn(bad, text)

    def test_a_file_error_says_what_windows_said(self):
        self.assertEqual(plain(PermissionError(13, "Permission denied", "x.txt")), "Permission denied.")

    def test_a_reply_that_is_not_json_names_the_service(self):
        resp = requests.Response()
        resp.status_code, resp.url, resp._content = 200, NWS, b"<html>sign in</html>"
        with mock.patch.object(http.session(), "get", return_value=resp):
            with self.assertRaises(requests.JSONDecodeError) as caught:
                http.get_json(NWS)
        self.assertEqual(plain(caught.exception), "The National Weather Service sent a reply WeatherFast "
                                                  "couldn't read. Try again in a few minutes.")

    def logged(self, *exceptions):
        with tempfile.TemporaryDirectory() as folder:
            errors.start_log(folder)
            handler = errors.log.handlers[-1]
            try:
                for e in exceptions:
                    plain(e)
            finally:
                handler.close()
                errors.log.removeHandler(handler)
            path = os.path.join(folder, "errors.log")
            if not os.path.exists(path):
                return ""
            with open(path, encoding="utf-8") as f:
                return f.read()

    def test_details_go_to_the_log_without_places_or_searches(self):
        text = self.logged(
            failed(requests.ConnectionError, text="HTTPSConnectionPool(host='api.weather.gov', port=443): Max "
                   "retries exceeded with url: /alerts/active?point=43.07,-89.38 (Caused by X)"),
            failed(requests.HTTPError, status=500, text="500 Server Error for url: "
                   "https://nominatim.openstreetmap.org/search?q=12+Elm+Street&format=json"))
        self.assertIn("HTTPSConnectionPool", text)
        self.assertIn("/alerts/active?... (Caused by X)", text)
        for private in ("43.07", "-89.38", "Elm"):
            self.assertNotIn(private, text)

    def test_an_unexpected_error_logs_where_it_happened(self):
        try:
            {}["current"]
        except KeyError as e:
            text = self.logged(e)
        self.assertIn("Traceback", text)
        self.assertIn("test_errors.py", text)

    def test_a_reply_with_no_alert_list_is_logged(self):
        self.assertIn("couldn't read", self.logged(PlainError("X sent a reply WeatherFast couldn't read.")))

    def test_no_coverage_is_not_logged_as_an_error(self):
        self.assertEqual(self.logged(alert_service.NoAlertCoverage("Not covered.")), "")


if __name__ == "__main__":
    unittest.main()

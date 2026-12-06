# Odoo 20.0, built from Odoo's nightly source archive. nixpkgs has no
# odoo20 yet; this follows its odoo19 recipe with the Odoo 20 changes:
#
# - Python 3.13 (Odoo 20 supports 3.12 to 3.14).
# - pypdf instead of PyPDF2 (setup.py asks for pypdf), plus h11; xlwt is
#   gone from setup.py.
# - makeWrapperArgs as separate words (nixpkgs' odoo19 passes one string,
#   which makeWrapper rejects).
#
# Bump: pick the newest odoo_20.0.<date>.zip from
# https://nightly.odoo.com/20.0/nightly/src/, set odooRelease and the hash.
# Drop this file once nixpkgs ships odoo20.
{
  lib,
  fetchzip,
  python313,
  rtlcss,
  wkhtmltopdf,
}: let
  odooVersion = "20.0";
  odooRelease = "20261206";
  python = python313.override {self = python;};
in
  python.pkgs.buildPythonApplication rec {
    pname = "odoo";
    version = "${odooVersion}.${odooRelease}";
    pyproject = true;

    src = fetchzip {
      url = "https://nightly.odoo.com/${odooVersion}/nightly/src/odoo_${version}.zip";
      name = "odoo-${version}";
      hash = "sha256-BZ7v08BOMDMH+lNuKntCJM8QAfxjWsXXBxuCRvN1qcQ=";
    };

    # The websocket (gevent) server re-runs sys.argv[0]; point it at the
    # unwrapped script so it starts.
    postPatch = ''
      substituteInPlace odoo/service/server.py \
        --replace-fail 'sys.argv[0]' "'${placeholder "out"}/bin/.odoo-wrapped'"
    '';

    makeWrapperArgs = ["--prefix" "PATH" ":" (lib.makeBinPath [wkhtmltopdf rtlcss])];

    build-system = with python.pkgs; [
      setuptools
      distutils
    ];

    dependencies = with python.pkgs; [
      asn1crypto
      babel
      cbor2
      chardet
      cryptography
      docutils
      freezegun
      geoip2
      gevent
      greenlet
      h11
      idna
      jinja2
      libsass
      lxml
      lxml-html-clean
      markupsafe
      num2words
      ofxparse
      openpyxl
      passlib
      pillow
      polib
      psutil
      psycopg2
      pyopenssl
      pypdf
      pyserial
      python-dateutil
      python-ldap
      python-stdnum
      pytz
      pyusb
      qrcode
      reportlab
      requests
      rjsmin
      urllib3
      vobject
      werkzeug
      xlrd
      xlsxwriter
      zeep
    ];

    # Nothing to strip, and stripping takes minutes.
    dontStrip = true;

    meta = {
      description = "Open Source ERP and CRM";
      homepage = "https://www.odoo.com/";
      license = lib.licenses.lgpl3Only;
      mainProgram = "odoo";
      platforms = lib.platforms.linux;
    };
  }

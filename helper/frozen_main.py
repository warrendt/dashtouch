"""Console entry point for the bundled helper."""
import sys

if __name__ == '__main__':
    try:
        from dashtouch_helper.cli import main
    except Exception:
        # A missing native dependency can fail before the CLI parses self-check.
        sys.exit('FAIL')
    main()

package client

import "os"

// markDownloaded tells Windows that a file came from the internet, as a browser
// does, so it is checked before it can run. A disk that can't hold the mark,
// such as most USB sticks, keeps the file without it.
func markDownloaded(path string) error {
	os.WriteFile(path+":Zone.Identifier", []byte("[ZoneTransfer]\r\nZoneId=3\r\n"), 0600)
	return nil
}

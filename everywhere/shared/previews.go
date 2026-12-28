package shared

import (
	"context"
	"encoding/json"
	"strings"

	command "github.com/marcus/hilltop/internal/meet/embed"
)

// Preview is what would go with a message that says text. Its picture can be
// drawn from then on, in the message box and in the message.
func (h *Client) Preview(ctx context.Context, text string, typing bool) json.RawMessage {
	args := []string{"--json", "preview", "-"}
	if typing {
		args = append(args, "--typing")
	}
	turn := h.turn.Load()
	out := command.RunUntil(ctx, args, text)
	var got struct {
		Preview struct{ Picture struct{ ID, Path string } }
	}
	if json.Unmarshal(out, &got) == nil && got.Preview.Picture.Path != "" && turn == h.turn.Load() {
		h.album.add(&h.album.kept, got.Preview.Picture.ID+"-small", got.Preview.Picture.Path)
	}
	return answer(out)
}

// The players a card can hold. The command makes these addresses.
var players = []string{"https://www.youtube-nocookie.com/embed/", "https://player.vimeo.com/video/"}

func Plays(address string) bool {
	for _, p := range players {
		if strings.HasPrefix(address, p) {
			return true
		}
	}
	return false
}

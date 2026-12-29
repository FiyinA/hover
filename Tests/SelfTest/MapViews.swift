import Foundation

@testable import DiveKit

// MARK: Google Maps and Google Earth are opened and read by their address
@MainActor func mapViewsChecks() {
    let earth = URL(string: "https://earth.google.com/web/search/Mont+Blanc/@45.8326,6.8652,4700a,15000d,35y,90h,65t,0r/data=CgRCAggB")!
    let maps = URL(string: "https://www.google.com/maps/@48.8584,2.2945,4822m/data=!3m1!1e3?entry=ttu&g_ep=abc")!
    check(
        Agent.addressNote(earth) == "Full address of this page: https://earth.google.com/web/search/Mont+Blanc/@45.8326,6.8652,4700a,15000d,35y,90h,65t,0r",
        "the view of Google Earth is given in numbers")
    check(MapView.address(maps) == "https://www.google.com/maps/@48.8584,2.2945,4822m", "so is the one of Google Maps, without what only the site reads")
    check(MapView.address(URL(string: "https://www.google.com/maps")!) == nil, "an address without a view says nothing")
    for other in ["https://www.google.com/search?q=maps", "https://example.com/maps/@1,2,3z", "https://google.com.evil.net/maps/@1,2,3z"] {
        check(MapView.site(URL(string: other)) == nil, "not a map of Google: \(other)")
    }
    check(MapView.site(URL(string: "https://maps.google.fr/?q=Lyon")) == .maps, "Google Maps in another country")

    check(MapView.replaces(earth, with: "https://earth.google.com/web/@45.8,6.8,4700a,15000d,35y,180h,65t,0r"), "another view of Google Earth takes its tab")
    check(!MapView.replaces(earth, with: maps.absoluteString) && !MapView.replaces(maps, with: "https://en.wikipedia.org/wiki/Paris"), "another site does not")
    check(!MapView.replaces(nil, with: maps.absoluteString), "nor does a map when no map is in front")

    for (address, numbers) in [
        ("https://www.openstreetmap.org/search?query=Rifugio+Bonatti#map=19/45.846917/7.033661", ["45.846917", "7.033661", "zoom 19"]),
        ("https://www.openstreetmap.org/node/1#map=5/-33.9/18.42&layers=C", ["-33.9", "18.42", "zoom 5"]),
        ("https://hiking.waymarkedtrails.org/#route?id=124456&type=relation&map=10.0/45.88/6.95", ["45.88", "6.95"]),
        ("https://gpx.studio/app#9.74/45.8776/6.9175/0/70", ["45.8776", "6.9175", "zoom 9.74"]),
    ] {
        let note = Agent.addressNote(URL(string: address)) ?? ""
        check(numbers.allSatisfy(note.contains), "where the map is centred, in numbers: \(address)")
        check(!note.contains("query") && !note.contains("id="), "nothing else of the address: \(address)")
    }
    for other in [
        "https://example.com/#2/3/4", "https://example.com/#map=12/95.1/7.0", "https://example.com/news#part/45.8/7.0", "https://www.openstreetmap.org/",
    ] {
        check(Agent.addressNote(URL(string: other)) == nil, "not the centre of a map: \(other)")
    }
    let found = URL(string: "https://www.openstreetmap.org/search?query=Bonatti#map=19/45.8/7.03")!
    check(MapView.replaces(found, with: "https://www.openstreetmap.org/search?query=Bertone"), "the next search on OpenStreetMap takes its tab")
    check(!MapView.replaces(found, with: maps.absoluteString), "Google Maps does not")
    check(MapView.asksPosition("Écris les coordonnées de chaque refuge") && MapView.asksPosition("Its latitude?"), "a position is asked for")
    check(!MapView.asksPosition("Coordinate with the team"), "nothing about a position")

    func notes(_ request: String) -> String { Agent.hints(for: request).joined() }
    for request in ["Show me Lyon on Google Maps", "Show me the Louvre in Street View", "Donne-moi l’itinéraire de Lyon à Nice"] {
        check(notes(request).contains("maps/dir/?api=1") && !notes(request).contains("earth.google.com"), "the addresses of Google Maps: \(request)")
    }
    for request in [
        "Show me Mount Fuji on Google Earth", "Montre-moi le Cervin sur Google Earth", "Look straight down" + MapView.words("Google Earth - Google Chrome"),
    ] {
        check(notes(request).contains("earth.google.com/web/@") && !notes(request).contains("maps/dir/"), "the addresses of Google Earth: \(request)")
    }
    check(notes("Get the position of Lyon on OpenStreetMap").contains("openstreetmap.org/search?query="), "how a place is found on OpenStreetMap")
    for request in ["Get directions on OpenStreetMap", "Look straight down", "What on earth is this page about?"] {
        check(!notes(request).contains("api=1") && !notes(request).contains("earth.google.com"), "no address of a map: \(request)")
    }
    check(notes("Mets un repère sur chaque musée dans Google Earth").contains("Local KML file"), "how to make a map with pins")
    check(!notes("Show me Rome on Google Earth").contains("KML"), "only when pins are asked for")
    for request in ["Trace the lava field on Google Earth and name it", "Draw a polygon around the lake on Google Earth"] {
        check(notes(request).contains("trace_area once"), "how to draw a shape: \(request)")
    }
    check(!notes("Show me Rome on Google Earth").contains("trace_area"), "only when a shape is asked for")
    check(
        notes("Show the historical imagery of 2020 on Google Earth").contains("line of years")
            && !notes("Show me Rome on Google Earth").contains("line of years"),
        "how to look at the past")
    check(notes("On Google Earth, present the map full screen").contains("play icon"), "how to present a map")
    let tools = HoloTools.schemas(for: "Get closer" + MapView.words("Google Earth")).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
    check(tools.contains("zoom"), "Google Earth in front brings the zoom")
}

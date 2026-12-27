from apps.server.artists import artist_credits


def test_collaborators_group_without_touching_original_credits():
    pairs = [
        ('Kendrick Lamar', 'Kendrick Lamar'),
        ('Kendrick Lamar/Anna Wise', 'Kendrick Lamar'),
        ('KENDRICK LAMAR/Dr. Dre', None),
        ('Kendrick Lamar feat. Jay Rock', None),
        ('Nas/AZ/Olu Dara', 'Nas'),
        ('Nas', None),
        ('Nas/Q-Tip', None),
        ('Travis Scott/Future/2 Chainz', 'Travis Scott'),
        ('AC/DC', 'AC/DC'),
        ('A/B', None),
        ('Simon & Garfunkel', 'Simon & Garfunkel'),
        ('Earth, Wind & Fire', None),
        ('Guest; Guest', None),
    ]
    result = artist_credits(pairs)
    assert result[pairs[1]] == ['Kendrick Lamar', 'Anna Wise']
    assert result[pairs[2]] == ['Kendrick Lamar', 'Dr. Dre']
    assert result[pairs[3]] == ['Kendrick Lamar', 'Jay Rock']
    assert result[pairs[4]] == ['Nas', 'AZ', 'Olu Dara']
    assert result[pairs[6]] == ['Nas', 'Q-Tip']
    assert result[pairs[7]] == ['Travis Scott', 'Future', '2 Chainz']
    for pair in pairs[8:12]:
        assert result[pair] == [pair[0]]
    assert result[pairs[12]] == ['Guest']
    assert result == artist_credits(reversed(pairs))


def test_preserve_ambiguous_slash_and_complete_tag():
    pairs = [('Solo', None), ('Solo/Guest', 'Solo/Guest'), ('One/Two', None), ('Lead/Guest', 'Lead')]
    result = artist_credits(pairs)
    assert result[pairs[1]] == ['Solo/Guest']
    assert result[pairs[2]] == ['One/Two']
    assert result[pairs[3]] == ['Lead', 'Guest']
